import Foundation

struct PersistenceStore {
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    let stateURL: URL

    init(fileManager: FileManager = .default) {
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        let directory = applicationSupport.appendingPathComponent("RepoWatch", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        stateURL = directory.appendingPathComponent("state.json")

        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func load() -> PersistedState {
        if let data = try? Data(contentsOf: stateURL),
           let state = try? decoder.decode(PersistedState.self, from: data) {
            return state
        }
        let backupURL = stateURL.appendingPathExtension("backup")
        if let data = try? Data(contentsOf: backupURL),
           let state = try? decoder.decode(PersistedState.self, from: data) {
            return state
        }
        return .empty
    }

    @discardableResult
    func save(_ state: PersistedState) -> String? {
        do {
            let data = try encoder.encode(state)
            if let existing = try? Data(contentsOf: stateURL) {
                try existing.write(to: stateURL.appendingPathExtension("backup"), options: .atomic)
            }
            try data.write(to: stateURL, options: .atomic)
            return nil
        } catch {
            return "RepoWatch could not save its monitoring state: \(error.localizedDescription)"
        }
    }
}
