import SwiftUI

struct ContentView: View {
    @StateObject private var health = HealthKitManager()
    @StateObject private var ppg = CameraPPGManager()
    @StateObject private var store = RecordStore()

    @State private var systolicText = ""
    @State private var diastolicText = ""
    @State private var pulseText = ""
    @State private var noteText = ""
    @State private var saveMessage = ""

    @State private var breathCount = 0
    @State private var breathStart: Date?
    @State private var manualRespiratoryRate: Double?

    var body: some View {
        NavigationStack {
            List {
                Section("Apple Watch / HealthKit") {
                    metricRow(title: "心率", value: health.latestHeartRate, unit: "bpm", date: health.latestHeartRateDate)
                    metricRow(title: "呼吸率（睡眠）", value: health.latestRespiratoryRate, unit: "次/分", date: health.latestRespiratoryRateDate)
                    metricRow(title: "血氧（Apple Watch）", value: health.latestOxygenSaturation, unit: "%", date: health.latestOxygenSaturationDate)
                    if let systolic = health.latestSystolic, let diastolic = health.latestDiastolic {
                        HStack {
                            Text("血壓")
                            Spacer()
                            Text("\(Int(systolic.rounded()))/\(Int(diastolic.rounded())) mmHg")
                                .foregroundStyle(.secondary)
                        }
                        if let date = health.latestBloodPressureDate {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack {
                            Text("血壓")
                            Spacer()
                            Text("尚無資料").foregroundStyle(.secondary)
                        }
                    }
                    Text(health.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("授權並讀取最新資料") {
                        Task { await health.requestAuthorization() }
                    }
                    Button("重新整理") {
                        Task { await health.refresh() }
                    }
                }

                Section("相機心率估算（測試）") {
                    Text(ppg.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if ppg.isMeasuring {
                        ProgressView(value: ppg.progress)
                        HStack {
                            Text("閃光燈")
                            Spacer()
                            Text(ppg.torchOn ? "已開啟" : "未開啟")
                                .foregroundStyle(ppg.torchOn ? .green : .red)
                        }
                        HStack {
                            Text("即時訊號（紅色亮度）")
                            Spacer()
                            Text(String(format: "%.3f", ppg.liveRedValue))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        HStack {
                            Text("已收集樣本")
                            Spacer()
                            Text("\(ppg.sampleCount)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    HStack {
                        Text("估算心率")
                        Spacer()
                        Text(ppg.estimatedBPM.map { "\(Int($0.rounded())) bpm" } ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("訊號品質")
                        Spacer()
                        Text(ppg.signalQuality).foregroundStyle(.secondary)
                    }
                    if ppg.isMeasuring {
                        Button("取消量測", role: .destructive) { ppg.stop() }
                    } else {
                        Button("開始 30 秒量測") { ppg.start() }
                    }
                }

                Section("呼吸率手動計數（測試）") {
                    Text("開始後，每吸一口氣點一次；約 30 秒後按完成。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("已計次數")
                        Spacer()
                        Text("\(breathCount)").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("估算呼吸率")
                        Spacer()
                        Text(manualRespiratoryRate.map { String(format: "%.1f 次/分", $0) } ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    if breathStart == nil {
                        Button("開始計數") {
                            breathCount = 0
                            manualRespiratoryRate = nil
                            breathStart = Date()
                        }
                    } else {
                        Button("點一下 = 吸一口氣") { breathCount += 1 }
                        Button("完成") {
                            if let start = breathStart {
                                let elapsed = Date().timeIntervalSince(start)
                                if elapsed >= 10 {
                                    manualRespiratoryRate = Double(breathCount) / elapsed * 60
                                }
                            }
                            breathStart = nil
                        }
                    }
                }

                Section("血壓手動輸入") {
                    TextField("收縮壓（mmHg）", text: $systolicText)
                        .keyboardType(.numberPad)
                    TextField("舒張壓（mmHg）", text: $diastolicText)
                        .keyboardType(.numberPad)
                    TextField("脈搏（選填）", text: $pulseText)
                        .keyboardType(.numberPad)
                    TextField("備註（選填）", text: $noteText)
                    Button("儲存血壓") { saveBloodPressure() }
                    if !saveMessage.isEmpty {
                        Text(saveMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("血壓歷史紀錄") {
                    if store.records.isEmpty {
                        Text("尚無紀錄").foregroundStyle(.secondary)
                    } else {
                        ForEach(store.records) { record in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(record.systolic)/\(record.diastolic) mmHg" + (record.pulse.map { "，脈搏 \($0)" } ?? ""))
                                Text(record.date.formatted(date: .abbreviated, time: .shortened) + (record.note.isEmpty ? "" : "，\(record.note)"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Text("本 APP 為自己測試用，不是醫療器材，不作診斷。相機心率與呼吸計數為估算；血壓請以合格血壓計量測為準。身體不適或數值異常請就醫。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("健康測試")
            .task {
                await health.refresh()
            }
        }
    }

    @ViewBuilder
    private func metricRow(title: String, value: Double?, unit: String, date: Date?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value.map { "\(Int($0.rounded())) \(unit)" } ?? "尚無資料")
                .foregroundStyle(.secondary)
        }
        if let date {
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func saveBloodPressure() {
        guard let systolic = Int(systolicText), let diastolic = Int(diastolicText),
              systolic > diastolic, systolic >= 50, systolic <= 300,
              diastolic >= 30, diastolic <= 200 else {
            saveMessage = "請輸入合理的收縮壓與舒張壓（收縮壓需大於舒張壓）"
            return
        }
        let record = BloodPressureRecord(
            date: Date(),
            systolic: systolic,
            diastolic: diastolic,
            pulse: Int(pulseText),
            note: noteText
        )
        store.add(record)
        Task {
            let saved = await health.saveBloodPressure(systolic: systolic, diastolic: diastolic, date: record.date)
            saveMessage = saved ? "已儲存，並同步到 Apple 健康" : "已存入 APP 紀錄；HealthKit 同步失敗，請檢查權限"
        }
        systolicText = ""
        diastolicText = ""
        pulseText = ""
        noteText = ""
    }
}
