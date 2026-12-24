import Foundation

struct PersistedState: Codable {
    var active: [Item]
    var completed: [Item]
    var suppressedExternalIDs: [String]

    init(active: [Item] = [], completed: [Item] = [], suppressedExternalIDs: [String] = []) {
        self.active = active
        self.completed = completed
        self.suppressedExternalIDs = suppressedExternalIDs
    }

    private enum CodingKeys: String, CodingKey {
        case active
        case completed
        case suppressedExternalIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        active = try container.decodeIfPresent([Item].self, forKey: .active) ?? []
        completed = try container.decodeIfPresent([Item].self, forKey: .completed) ?? []
        suppressedExternalIDs = try container.decodeIfPresent([String].self, forKey: .suppressedExternalIDs) ?? []
    }
}

enum Persistence {
    private static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("DevDay", isDirectory: true)
    }

    private static var fileURL: URL {
        directoryURL.appendingPathComponent("state.json")
    }

    static func load() -> PersistedState {
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(PersistedState.self, from: data)
        } catch {
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                return PersistedState()
            }
            NSLog("DevDay: failed to load state: \(error.localizedDescription)")
            return PersistedState()
        }
    }

    static func save(_ state: PersistedState) {
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("DevDay: failed to save state: \(error.localizedDescription)")
        }
    }
}
