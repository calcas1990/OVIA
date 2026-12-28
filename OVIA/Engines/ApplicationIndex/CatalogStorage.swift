import Foundation

/// All access is serialized on the index queue, including explicit Finder drops.
final class CatalogStorage: @unchecked Sendable {
    enum Request {
        case scan(roots: [URL])
        case changes([String])
        case add([URL])
        case refresh(UUID)
        case restore(UUID)
    }

    struct Result {
        let records: [UUID: AppRecord]
        let search: SearchIndex
        let watch: Set<String>
        let added: [UUID]
    }

    private let file: URL
    private let backup: URL
    private var roots = [URL]()
    private var snapshot = CatalogSnapshot()
    private var loaded = false
    private var validData: Data?
    private var scope: [URL] {
        roots + snapshot.records.values.filter(\.manual).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    init(directory: URL) {
        file = directory.appendingPathComponent("Applications.json")
        backup = directory.appendingPathComponent("Applications.previous.json")
    }

    private func load(_ url: URL) throws -> CatalogSnapshot {
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let schemaVersion: Int }
        let decoder = JSONDecoder()
        guard try decoder.decode(Header.self, from: data).schemaVersion == 1 else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let decoded = try decoder.decode(CatalogSnapshot.self, from: data)
        guard decoded.records.allSatisfy({ $0.key == $0.value.id && $0.value.path.hasPrefix("/") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var safe = decoded
        for item in decoded.records.values where item.available {
            let url = URL(fileURLWithPath: item.path, isDirectory: true)
            if !AppDiscovery.permitted(url) || url.pathExtension.lowercased() != "app" {
                safe.records[item.id]?.available = false
            }
        }
        validData = data
        return safe
    }

    func open() throws -> Result? {
        guard !loaded else { return nil }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path) {
            do { snapshot = try load(file) }
            catch let error as CocoaError where error.code == .fileReadUnsupportedScheme { throw error }
            catch {
                snapshot = try load(backup)
                let damaged = file.deletingLastPathComponent().appendingPathComponent("Applications-\(UUID()).damaged")
                try FileManager.default.copyItem(at: file, to: damaged)
                try validData?.write(to: file, options: .atomic)
            }
        } else if FileManager.default.fileExists(atPath: backup.path) {
            snapshot = try load(backup)
            try validData?.write(to: file, options: .atomic)
        }
        loaded = true
        return snapshot.records.isEmpty ? nil : result([])
    }

    private func result(_ additions: [UUID]) -> Result {
        let paths = scope.filter { AppDiscovery.permitted($0) }.map(\.path)
        return Result(records: snapshot.records, search: SearchIndex(records: Array(snapshot.records.values)),
                      watch: Set(paths), added: additions)
    }

    func process(_ request: Request) throws -> Result? {
        var next = snapshot
        var added = [UUID]()
        switch request {
        case .scan(let locations):
            roots = locations.filter(AppDiscovery.permitted)
            let scopes = scope
            next.merge(AppDiscovery.scan(scopes), scopes: scopes.map(\.path))
            let activePaths = Set(scopes.map(\.path))
            for item in next.records.values where item.available &&
                !activePaths.contains(where: { AppDiscovery.includes($0, item.path) }) {
                next.records[item.id]?.available = false
            }
        case .changes(let paths):
            let all = scope.map(\.path)
            let scopes = Set(paths.compactMap { AppDiscovery.scopeForEvent($0, roots: all) })
            guard !scopes.isEmpty else { return nil }
            next.merge(AppDiscovery.scan(scopes.map { URL(fileURLWithPath: $0) }), scopes: Array(scopes))
        case .add(let urls):
            var seen = Set<String>()
            let items = urls.compactMap { url -> AppRecord? in
                guard seen.insert(url.path).inserted, var app = AppDiscovery.read(url) else { return nil }
                app.manual = true
                return app
            }
            next.merge(items, scopes: items.map(\.path))
            added = items.compactMap { app in next.records.values.first { $0.available && $0.path == app.path }?.id }
        case .refresh(let id):
            guard let record = next.records[id] else { return nil }
            let url = URL(fileURLWithPath: record.path)
            next.merge(AppDiscovery.scan([url]), scopes: [record.path])
            next.records[id]?.iconRevision &+= 1
        case .restore(let id):
            next.records[id]?.filtered = false
            next.records[id]?.restored = true
        }
        if snapshot != next {
            if FileManager.default.fileExists(atPath: file.path) {
                guard try Data(contentsOf: file) == validData else { throw CocoaError(.fileWriteFileExists) }
            }
            let data = try JSONEncoder().encode(next)
            try (validData ?? data).write(to: backup, options: .atomic)
            try data.write(to: file, options: .atomic)
            snapshot = next
            validData = data
        } else if case .changes = request {
            return nil
        }
        return result(added)
    }
}
