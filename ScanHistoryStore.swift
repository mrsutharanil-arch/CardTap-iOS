import Foundation

@MainActor
final class ScanHistoryStore: ObservableObject {
    @Published private(set) var records: [SavedScanRecord] = []

    private let storageKey = "bill_contact_scanner_history_v1"

    init() {
        load()
    }

    func add(_ record: SavedScanRecord) {
        records.insert(record, at: 0)
        if records.count > 30 {
            records = Array(records.prefix(30))
        }
        persist()
    }

    func clear() {
        records.removeAll()
        persist()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SavedScanRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
