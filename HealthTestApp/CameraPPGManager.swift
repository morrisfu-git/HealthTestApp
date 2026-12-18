import AVFoundation
import Combine
import Foundation
import QuartzCore

/// 相機 PPG 心率估算：手指覆蓋後鏡頭與閃光燈，分析紅色通道亮度變化。
/// 這是測試用估算，不是醫療量測。
@MainActor
final class CameraPPGManager: NSObject, ObservableObject {
    @Published var isMeasuring = false
    @Published var progress: Double = 0
    @Published var estimatedBPM: Double?
    @Published var signalQuality = "尚未量測"
    @Published var torchOn = false
    @Published var liveRedValue: Double = 0
    @Published var sampleCount = 0
    @Published var statusMessage = "iPhone 13 請用下方主鏡頭（Wide）：食指指腹輕覆下方鏡頭與閃光燈，保持不動 30 秒"

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "camera.ppg.queue")
    private var device: AVCaptureDevice?
    private var samples: [(time: Double, value: Double)] = []
    private var startTime: Double = 0
    private let duration: Double = 30

    func start() {
        guard !isMeasuring else { return }
        estimatedBPM = nil
        progress = 0
        samples = []
        torchOn = false
        liveRedValue = 0
        sampleCount = 0
        signalQuality = "量測中"
        statusMessage = "量測中，請保持手指不動、不要用力壓"

        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.statusMessage = "相機權限未允許，請到設定開啟"
                    self.signalQuality = "無法量測"
                    return
                }
                self.configureAndRun()
            }
        }
    }

    func stop() {
        finish(cancelled: true)
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .medium

            if self.session.inputs.isEmpty,
               let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
               let input = try? AVCaptureDeviceInput(device: camera),
               self.session.canAddInput(input) {
                self.session.addInput(input)
                self.device = camera
            }

            if self.session.outputs.isEmpty {
                self.output.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                self.output.alwaysDiscardsLateVideoFrames = true
                self.output.setSampleBufferDelegate(self, queue: self.queue)
                if self.session.canAddOutput(self.output) {
                    self.session.addOutput(self.output)
                }
            }
            self.session.commitConfiguration()

            self.startTime = CACurrentMediaTime()
            self.session.startRunning()

            // 閃光燈必須在 session 啟動後開啟，啟動前設定會被系統重置
            let torchOK = self.turnTorchOn()
            self.lockExposureForPPG()

            Task { @MainActor in
                self.isMeasuring = true
                self.torchOn = torchOK
                if !torchOK {
                    self.statusMessage = "閃光燈開啟失敗，請確認沒有其他 APP 占用相機後重測"
                }
            }
        }
    }

    /// 開啟閃光燈並確認真的亮了；失敗時延遲重試一次。
    private func turnTorchOn() -> Bool {
        guard let camera = device, camera.hasTorch, camera.isTorchAvailable else { return false }
        for attempt in 0..<2 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.5) }
            do {
                try camera.lockForConfiguration()
                try camera.setTorchModeOn(level: 1.0)
                camera.unlockForConfiguration()
            } catch {
                continue
            }
            if camera.isTorchActive { return true }
        }
        return camera.isTorchActive
    }

    /// 鎖定曝光/對焦/白平衡，避免自動曝光把手指畫面洗白、脈搏訊號消失。
    private func lockExposureForPPG() {
        guard let camera = device else { return }
        do {
            try camera.lockForConfiguration()
            if camera.isFocusModeSupported(.locked) { camera.focusMode = .locked }
            if camera.isWhiteBalanceModeSupported(.locked) { camera.whiteBalanceMode = .locked }
            if camera.isExposureModeSupported(.custom) {
                let format = camera.activeFormat
                let iso = min(max(format.minISO, 50), format.maxISO)
                camera.setExposureModeCustom(
                    duration: CMTimeMake(value: 1, timescale: 60),
                    iso: iso,
                    completionHandler: nil
                )
            } else if camera.isExposureModeSupported(.locked) {
                camera.exposureMode = .locked
            }
            camera.unlockForConfiguration()
        } catch {
            // 鎖定失敗不中斷量測，維持自動曝光
        }
    }

    private func finish(cancelled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            if let camera = self.device, camera.hasTorch {
                try? camera.lockForConfiguration()
                camera.torchMode = .off
                camera.unlockForConfiguration()
            }
            self.session.stopRunning()
        }

        isMeasuring = false
        torchOn = false
        if cancelled {
            statusMessage = "已取消量測"
            signalQuality = "尚未量測"
            progress = 0
            return
        }
        analyze()
    }

    private func analyze() {
        // 丟掉前 3 秒（手指剛放上、曝光穩定中），其餘重新取樣成均勻 30 Hz
        let usable = samples.filter { $0.time - startTime >= 3 }
        guard usable.count > 300, let first = usable.first, let last = usable.last,
              last.time - first.time > 15 else {
            signalQuality = "訊號不足"
            statusMessage = "樣本太少，請確認手指完全覆蓋鏡頭後重測"
            return
        }
        let fps = 30.0
        let count = Int((last.time - first.time) * fps)
        var signal: [Double] = []
        signal.reserveCapacity(count)
        var idx = 0
        for i in 0..<count {
            let t = first.time + Double(i) / fps
            while idx + 1 < usable.count && usable[idx + 1].time < t { idx += 1 }
            let a = usable[idx]
            let b = usable[min(idx + 1, usable.count - 1)]
            let span = max(b.time - a.time, 0.0001)
            let ratio = min(max((t - a.time) / span, 0), 1)
            signal.append(a.value + (b.value - a.value) * ratio)
        }

        // 去除緩慢漂移：減去 2 秒移動平均，再做 5 點平滑
        let window = 30
        var detrended: [Double] = []
        detrended.reserveCapacity(signal.count)
        var runningSum = 0.0
        for i in signal.indices {
            runningSum += signal[i]
            if i - window * 2 - 1 >= 0 { runningSum -= signal[i - window * 2 - 1] }
            let lo = max(0, i - window * 2)
            detrended.append(signal[i] - runningSum / Double(i - lo + 1))
        }
        var smoothed: [Double] = []
        for i in detrended.indices {
            let lo = max(0, i - 2), hi = min(detrended.count - 1, i + 2)
            smoothed.append(detrended[lo...hi].reduce(0, +) / Double(hi - lo + 1))
        }

        let mean = smoothed.reduce(0, +) / Double(smoothed.count)
        let variance = smoothed.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(smoothed.count)
        guard variance > 1e-10 else {
            signalQuality = "訊號太弱"
            statusMessage = "找不到脈搏訊號，請調整手指位置後重測"
            return
        }

        // 自相關找週期：lag 12...45（40...150 bpm），比數峰值穩定
        let minLag = 12, maxLag = 45
        var correlations: [Double] = []
        for lag in minLag...maxLag {
            var sum = 0.0
            for i in 0..<(smoothed.count - lag) {
                sum += (smoothed[i] - mean) * (smoothed[i + lag] - mean)
            }
            correlations.append(sum / Double(smoothed.count - lag) / variance)
        }
        // 自相關在最短 lag 必然最高（訊號與自己最像），直接取全域最大值會誤判成最高心率。
        // 正確作法：先找第一個波谷，再取波谷之後的最高峰，那才是心跳週期。
        var troughOffset = 0
        while troughOffset + 1 < correlations.count && correlations[troughOffset + 1] < correlations[troughOffset] {
            troughOffset += 1
        }
        let searchRange = troughOffset..<correlations.count
        guard let bestOffset = searchRange.max(by: { correlations[$0] < correlations[$1] }),
              bestOffset > troughOffset else {
            signalQuality = "訊號不穩"
            statusMessage = "無法估算，請重測"
            return
        }
        let bestCorrelation = correlations[bestOffset]
        guard bestCorrelation > 0.25 else {
            signalQuality = "訊號不穩"
            statusMessage = "脈搏訊號不夠規律，請保持不動並重測"
            return
        }

        // 拋物線內插，讓週期估計細於一個取樣點
        var lagEstimate = Double(minLag + bestOffset)
        if bestOffset > 0 && bestOffset < correlations.count - 1 {
            let y0 = correlations[bestOffset - 1]
            let y1 = correlations[bestOffset]
            let y2 = correlations[bestOffset + 1]
            let denom = y0 - 2 * y1 + y2
            if denom != 0 {
                lagEstimate += 0.5 * (y0 - y2) / denom
            }
        }
        estimatedBPM = 60.0 * fps / lagEstimate
        signalQuality = bestCorrelation > 0.6 ? "良好" : (bestCorrelation > 0.4 ? "普通" : "不穩，建議重測")
        statusMessage = "估算完成，請與 Apple Watch 心率比對"
        progress = 1
    }
}

extension CameraPPGManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        // BGRA：取中央區域紅色通道平均值
        var redSum = 0.0
        var count = 0
        let step = 8
        for y in stride(from: height / 3, to: height * 2 / 3, by: step) {
            for x in stride(from: width / 3, to: width * 2 / 3, by: step) {
                let offset = y * bytesPerRow + x * 4
                redSum += Double(bytes[offset + 2])
                count += 1
            }
        }
        guard count > 0 else { return }
        let redMean = redSum / Double(count) / 255.0
        let now = CACurrentMediaTime()

        Task { @MainActor in
            guard self.isMeasuring else { return }
            self.samples.append((time: now, value: redMean))
            self.liveRedValue = redMean
            self.sampleCount = self.samples.count
            let elapsed = now - self.startTime
            self.progress = min(1, elapsed / self.duration)
            if elapsed >= self.duration {
                self.finish(cancelled: false)
            }
        }
    }
}
