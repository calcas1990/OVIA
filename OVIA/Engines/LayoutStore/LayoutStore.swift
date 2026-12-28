import Foundation

enum LayoutStoreError: Error {
    case invalidData, unsupportedVersion, changedOnDisk
}

/// One writer per directory. The caller serializes saves in user action order.
final class LayoutStore<State: Codable> {
    private struct Header: Decodable {
        let schemaVersion: Int?
    }

    private struct Document: Codable {
        let schemaVersion: Int
        let payload: State
    }

    private let root: URL
    private let validate: (State) -> Bool
    private let autoBackupMinInterval: TimeInterval
    private let now: () -> Date
    private let isSubstantiveChange: ((State, State) -> Bool)?
    private var current: URL { root.appendingPathComponent("state.json") }
    private var snapshots: URL { root.appendingPathComponent("History", isDirectory: true) }
    private let files = FileManager.default
    private let maxBytes = 16 * 1024 * 1024
    private var lastData: Data?
    private var lastAutoBackupDate: Date?
    private(set) var recoveredFrom: URL?

    init(directory: URL,
         validate: @escaping (State) -> Bool,
         autoBackupMinInterval: TimeInterval = 0,
         now: @escaping () -> Date = Date.init,
         isSubstantiveChange: ((State, State) -> Bool)? = nil) {
        self.root = directory
        self.validate = validate
        self.autoBackupMinInterval = autoBackupMinInterval
        self.now = now
        self.isSubstantiveChange = isSubstantiveChange
    }

    func load() throws -> State? {
        recoveredFrom = nil
        let data = try currentData()
        lastData = data
        if let data {
            do {
                return try decode(data)
            } catch LayoutStoreError.unsupportedVersion {
                // A newer version's state must never be silently downgraded.
                throw LayoutStoreError.unsupportedVersion
            } catch {
                return try recover()
            }
        }
        return history().isEmpty ? nil : try recover()
    }

    private func recover() throws -> State {
        for file in history() {
            if let state = try? read(file) {
                recoveredFrom = file
                return state
            }
        }
        throw LayoutStoreError.invalidData
    }

    func save(_ state: State, automatic: Bool) throws {
        let data = try encode(state)
        let previous = try currentData()
        guard previous == lastData else { throw LayoutStoreError.changedOnDisk }
        guard data != previous else { return }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        if let previous {
            if recoveredFrom != nil {
                // Preserve the damaged original for manual recovery.
                let quarantine = root.appendingPathComponent("damaged-\(UUID()).json")
                try previous.write(to: quarantine, options: .withoutOverwriting)
            } else {
                let prevState = try decode(previous)
                if automatic {
                    let substantive = isSubstantiveChange?(prevState, state) ?? true
                    if substantive && shouldWriteAutoBackup(for: previous) {
                        try snapshot(previous, automatic: true)
                    }
                }
            }
        }
        try data.write(to: current, options: .atomic)
        lastData = data
        recoveredFrom = nil
    }

    func backup(_ state: State) throws {
        try snapshot(encode(state), automatic: false)
    }

    func history() -> [URL] {
        let entries = (try? files.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { file in
            guard file.pathExtension == "json" else { return false }
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            return parts.count == 3 && UInt64(parts[0]) != nil &&
                (parts[1] == "auto" || parts[1] == "manual") && UUID(uuidString: String(parts[2])) != nil
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func read(_ url: URL) throws -> State {
        try decode(boundedData(url))
    }

    func export(_ state: State, to url: URL) throws {
        try encode(state).write(to: url, options: .atomic)
    }

    func clearHistory() throws {
        let entries = history()
        for file in entries {
            let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if info.isRegularFile == true && info.isSymbolicLink != true {
                try files.removeItem(at: file)
            }
        }
        lastAutoBackupDate = nil
    }

    private func shouldWriteAutoBackup(for previousData: Data) -> Bool {
        let currentTime = now()
        let latestAuto = history().first { $0.lastPathComponent.contains("_auto_") }
        if lastAutoBackupDate == nil, let latestAuto,
           let stamp = Double(latestAuto.lastPathComponent.prefix(while: \.isNumber)) {
            lastAutoBackupDate = Date(timeIntervalSince1970: stamp / 1_000_000)
        }
        if autoBackupMinInterval > 0, let last = lastAutoBackupDate,
           currentTime.timeIntervalSince(last) < autoBackupMinInterval {
            return false
        }
        if let latestAuto, let existing = try? boundedData(latestAuto), existing == previousData {
            return false
        }
        return true
    }

    private func snapshot(_ data: Data, automatic: Bool) throws {
        try files.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let kind = automatic ? "_auto_" : "_manual_"
        let currentTime = now()
        let stamp = UInt64(currentTime.timeIntervalSince1970 * 1_000_000)
        let url = snapshots.appendingPathComponent("\(stamp)\(kind)\(UUID()).json")
        try data.write(to: url, options: .atomic)
        if automatic { lastAutoBackupDate = currentTime }
        // Automatic saves never evict a manual backup.
        let matching = history().filter { $0.lastPathComponent.contains(kind) }
        for expired in matching.dropFirst(20) {
            let info = try expired.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if info.isRegularFile == true && info.isSymbolicLink != true {
                try files.removeItem(at: expired)
            }
        }
    }

    private func currentData() throws -> Data? {
        do {
            return try boundedData(current)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func boundedData(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= maxBytes else { throw LayoutStoreError.invalidData }
        return try Data(contentsOf: url)
    }

    private func encode(_ state: State) throws -> Data {
        guard validate(state) else { throw LayoutStoreError.invalidData }
        let result = try JSONEncoder().encode(Document(schemaVersion: 1, payload: state))
        guard result.count <= maxBytes else { throw LayoutStoreError.invalidData }
        return result
    }

    private func decode(_ data: Data) throws -> State {
        let decoder = JSONDecoder()
        let state: State
        switch try decoder.decode(Header.self, from: data).schemaVersion {
        case nil, 0: // Unwrapped v0 payload. Only upgraded on an explicit save.
            state = try decoder.decode(State.self, from: data)
        case 1:
            state = try decoder.decode(Document.self, from: data).payload
        default:
            throw LayoutStoreError.unsupportedVersion
        }
        guard validate(state) else { throw LayoutStoreError.invalidData }
        return state
    }
}
