import Combine
import Foundation

struct BloodPressureRecord: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var systolic: Int
    var diastolic: Int
    var pulse: Int?
    var note: String
}

@MainActor
final class RecordStore: ObservableObject {
    @Published private(set) var records: [BloodPressureRecord] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("blood-pressure-records.json")
    }

    init() {
        load()
    }

    func add(_ record: BloodPressureRecord) {
        records.insert(record, at: 0)
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([BloodPressureRecord].self, from: data) else {
            return
        }
        records = decoded.sorted { $0.date > $1.date }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
