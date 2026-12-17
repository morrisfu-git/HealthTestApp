import Combine
import Foundation
import HealthKit

@MainActor
final class HealthKitManager: ObservableObject {
    @Published var latestHeartRate: Double?
    @Published var latestHeartRateDate: Date?
    @Published var latestRespiratoryRate: Double?
    @Published var latestRespiratoryRateDate: Date?
    @Published var latestSystolic: Double?
    @Published var latestDiastolic: Double?
    @Published var latestBloodPressureDate: Date?
    @Published var latestOxygenSaturation: Double?
    @Published var latestOxygenSaturationDate: Date?
    @Published var statusMessage = "尚未讀取 HealthKit"

    private let store = HKHealthStore()

    private var heartRateType: HKQuantityType { HKQuantityType(.heartRate) }
    private var respiratoryRateType: HKQuantityType { HKQuantityType(.respiratoryRate) }
    private var systolicType: HKQuantityType { HKQuantityType(.bloodPressureSystolic) }
    private var diastolicType: HKQuantityType { HKQuantityType(.bloodPressureDiastolic) }
    private var oxygenSaturationType: HKQuantityType { HKQuantityType(.oxygenSaturation) }

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            statusMessage = "這台裝置不支援 HealthKit"
            return
        }
        let readTypes: Set<HKObjectType> = [heartRateType, respiratoryRateType, systolicType, diastolicType, oxygenSaturationType]
        let shareTypes: Set<HKSampleType> = [systolicType, diastolicType]
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
            statusMessage = "HealthKit 權限已處理，正在讀取最新資料"
            await refresh()
        } catch {
            statusMessage = "HealthKit 授權失敗：\(error.localizedDescription)"
        }
    }

    func refresh() async {
        async let heart = latestSample(for: heartRateType)
        async let respiratory = latestSample(for: respiratoryRateType)
        async let systolic = latestSample(for: systolicType)
        async let diastolic = latestSample(for: diastolicType)
        async let oxygen = latestSample(for: oxygenSaturationType)

        let heartSample = await heart
        let respiratorySample = await respiratory
        let systolicSample = await systolic
        let diastolicSample = await diastolic
        let oxygenSample = await oxygen

        let perMinute = HKUnit.count().unitDivided(by: .minute())
        latestHeartRate = heartSample?.quantity.doubleValue(for: perMinute)
        latestHeartRateDate = heartSample?.endDate
        latestRespiratoryRate = respiratorySample?.quantity.doubleValue(for: perMinute)
        latestRespiratoryRateDate = respiratorySample?.endDate
        latestSystolic = systolicSample?.quantity.doubleValue(for: .millimeterOfMercury())
        latestDiastolic = diastolicSample?.quantity.doubleValue(for: .millimeterOfMercury())
        latestBloodPressureDate = systolicSample?.endDate ?? diastolicSample?.endDate
        // HealthKit 血氧以 0...1 儲存，顯示時換成百分比
        latestOxygenSaturation = oxygenSample.map { $0.quantity.doubleValue(for: .percent()) * 100 }
        latestOxygenSaturationDate = oxygenSample?.endDate

        if latestHeartRate == nil && latestRespiratoryRate == nil {
            statusMessage = "HealthKit 暫無心率／呼吸率資料。請確認 Apple Watch 已配對、睡眠追蹤已開啟，並允許本 APP 讀取。"
        } else {
            statusMessage = "已讀取 HealthKit 最新資料"
        }
    }

    func saveBloodPressure(systolic: Int, diastolic: Int, date: Date = Date()) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let systolicSample = HKQuantitySample(
            type: systolicType,
            quantity: HKQuantity(unit: .millimeterOfMercury(), doubleValue: Double(systolic)),
            start: date,
            end: date
        )
        let diastolicSample = HKQuantitySample(
            type: diastolicType,
            quantity: HKQuantity(unit: .millimeterOfMercury(), doubleValue: Double(diastolic)),
            start: date,
            end: date
        )
        guard let correlationType = HKObjectType.correlationType(forIdentifier: .bloodPressure) else {
            return false
        }
        let correlation = HKCorrelation(
            type: correlationType,
            start: date,
            end: date,
            objects: [systolicSample, diastolicSample]
        )
        do {
            try await store.save(correlation)
            await refresh()
            return true
        } catch {
            statusMessage = "血壓存入 HealthKit 失敗：\(error.localizedDescription)"
            return false
        }
    }

    private func latestSample(for type: HKQuantityType) async -> HKQuantitySample? {
        await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                continuation.resume(returning: samples?.first as? HKQuantitySample)
            }
            store.execute(query)
        }
    }
}
