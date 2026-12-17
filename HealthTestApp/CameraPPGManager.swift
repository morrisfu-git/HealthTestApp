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
        guard samples.count > 300 else {
            signalQuality = "訊號不足"
            statusMessage = "樣本太少，請確認手指完全覆蓋鏡頭後重測"
            return
        }

        // 去除緩慢漂移：減去移動平均
        let values = samples.map(\.value)
        let window = 45
        var detrended: [Double] = []
        detrended.reserveCapacity(values.count)
        for i in values.indices {
            let lo = max(0, i - window)
            let hi = min(values.count - 1, i + window)
            let slice = values[lo...hi]
            let mean = slice.reduce(0, +) / Double(slice.count)
            detrended.append(values[i] - mean)
        }

        let mean = detrended.reduce(0, +) / Double(detrended.count)
        let variance = detrended.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(detrended.count)
        let std = sqrt(variance)
        guard std > 0.0001 else {
            signalQuality = "訊號太弱"
            statusMessage = "找不到脈搏訊號，請調整手指位置後重測"
            return
        }

        // 峰值偵測：高於 0.5 個標準差、間隔至少 0.4 秒（上限 150 bpm）
        var peakTimes: [Double] = []
        for i in 1..<(detrended.count - 1) {
            let v = detrended[i]
            guard v > std * 0.5, v >= detrended[i - 1], v >= detrended[i + 1] else { continue }
            let t = samples[i].time
            if let last = peakTimes.last, t - last < 0.4 { continue }
            peakTimes.append(t)
        }

        guard peakTimes.count >= 10 else {
            signalQuality = "訊號不穩"
            statusMessage = "有效心跳太少，請保持不動並重測"
            return
        }

        var intervals: [Double] = []
        for i in 1..<peakTimes.count {
            let interval = peakTimes[i] - peakTimes[i - 1]
            if interval >= 0.4 && interval <= 1.5 {
                intervals.append(interval)
            }
        }
        guard intervals.count >= 8 else {
            signalQuality = "訊號不穩"
            statusMessage = "心跳間隔不穩，請重測"
            return
        }

        let sorted = intervals.sorted()
        let median = sorted[sorted.count / 2]
        estimatedBPM = 60.0 / median

        let intervalMean = intervals.reduce(0, +) / Double(intervals.count)
        let intervalStd = sqrt(intervals.reduce(0) { $0 + ($1 - intervalMean) * ($1 - intervalMean) } / Double(intervals.count))
        let cv = intervalMean > 0 ? intervalStd / intervalMean : 1
        signalQuality = cv < 0.08 ? "良好" : (cv < 0.15 ? "普通" : "不穩，建議重測")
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
