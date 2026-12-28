import Foundation

/// All access is serialized on the index queue, including explicit Finder drops and custom app edits.
final class CatalogStorage: @unchecked Sendable {
    enum Request {
        case scan(roots: [URL], customApps: [URL]? = nil)
        case changes([String])
        case add([URL])
        case removeCustom([URL])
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
    private var customAppURLs = [URL]()
    private var snapshot = CatalogSnapshot()
    private var loaded = false
    private var validData: Data?

    private var manualURLs: [URL] {
        var seen = Set<String>()
        var combined = [URL]()
        for url in customAppURLs {
            if seen.insert(url.standardizedFileURL.path).inserted {
                combined.append(url)
            }
        }
        for rec in snapshot.records.values where rec.manual {
            let url = URL(fileURLWithPath: rec.path, isDirectory: true)
            if seen.insert(url.standardizedFileURL.path).inserted {
                combined.append(url)
            }
        }
        return combined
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
            let itemURL = URL(fileURLWithPath: item.path, isDirectory: true)
            if itemURL.pathExtension.lowercased() != "app" {
                safe.records[item.id]?.available = false
            } else if !item.manual && AppDiscovery.resolveBundleURL(itemURL) == nil && !AppDiscovery.permitted(itemURL) {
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

    private func watchablePaths() -> Set<String> {
        var paths = Set(roots.filter(AppDiscovery.permitted).map(\.path))
        for url in manualURLs {
            var st = stat()
            if stat(url.path, &st) == 0 {
                paths.insert(url.path)
            }
        }
        return paths
    }

    private func result(_ additions: [UUID]) -> Result {
        Result(records: snapshot.records,
               search: SearchIndex(records: Array(snapshot.records.values)),
               watch: watchablePaths(),
               added: additions)
    }

    func process(_ request: Request) throws -> Result? {
        var next = snapshot
        var added = [UUID]()
        switch request {
        case .scan(let locations, let explicitCustom):
            roots = locations.filter { url in
                if url.pathExtension.lowercased() == "app" {
                    return AppDiscovery.resolveBundleURL(url) != nil || AppDiscovery.permitted(url)
                }
                return AppDiscovery.permitted(url)
            }
            if let explicitCustom {
                customAppURLs = explicitCustom
                let allowedCustomPaths = Set(explicitCustom.flatMap { u -> [String] in
                    var out = [u.standardizedFileURL.path.lowercased(), AppDiscovery.canonicalFileURL(u).path.lowercased()]
                    if let resolved = AppDiscovery.resolveBundleURL(u) {
                        out.append(resolved.path.lowercased())
                    }
                    return out
                })
                for item in next.records.values where item.manual {
                    if !allowedCustomPaths.contains(item.path.lowercased()) {
                        next.records[item.id]?.manual = false
                    }
                }
            }

            var byCanonicalPath = [String: AppRecord]()
            var orderedDiscovered = [AppRecord]()

            for app in AppDiscovery.scan(roots, allowExternalRoots: false) {
                let key = app.path.lowercased()
                byCanonicalPath[key] = app
                orderedDiscovered.append(app)
            }

            let customTargets: [URL] = {
                if let explicitCustom { return explicitCustom }
                return next.records.values.filter(\.manual).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
            }()

            for var customApp in AppDiscovery.scan(customTargets, allowExternalRoots: true) {
                customApp.manual = true
                customApp.filtered = false
                let key = customApp.path.lowercased()
                if let existingIdx = orderedDiscovered.firstIndex(where: { $0.path.lowercased() == key }) {
                    orderedDiscovered[existingIdx].manual = true
                    orderedDiscovered[existingIdx].filtered = false
                    byCanonicalPath[key] = orderedDiscovered[existingIdx]
                } else {
                    byCanonicalPath[key] = customApp
                    orderedDiscovered.append(customApp)
                }
            }

            let allScopes = roots.map(\.path) + customTargets.map(\.path) + next.records.values.map(\.path)
            next.merge(orderedDiscovered, scopes: allScopes)

            let discoveredSet = Set(orderedDiscovered.map { $0.path.lowercased() })
            for item in next.records.values where item.available && !discoveredSet.contains(item.path.lowercased()) {
                next.records[item.id]?.available = false
            }

        case .changes(let paths):
            let manualPaths = manualURLs.map(\.path)
            let all = roots.map(\.path) + manualPaths
            let scopes = Set(paths.compactMap { AppDiscovery.scopeForEvent($0, roots: all) })
            guard !scopes.isEmpty else { return nil }
            let manualSet = Set(manualPaths.map { $0.lowercased() })
            var updated = [AppRecord]()
            for scopePath in scopes {
                let isManualScope = manualSet.contains(where: { AppDiscovery.includes($0, scopePath.lowercased()) })
                var scanned = AppDiscovery.scan([URL(fileURLWithPath: scopePath)], allowExternalRoots: isManualScope)
                if isManualScope {
                    for i in scanned.indices {
                        scanned[i].manual = true
                        scanned[i].filtered = false
                    }
                }
                updated.append(contentsOf: scanned)
            }
            next.merge(updated, scopes: Array(scopes))

        case .add(let urls):
            var seen = Set<String>()
            let items = urls.compactMap { url -> AppRecord? in
                guard var app = AppDiscovery.read(url, allowExternalLocation: true),
                      seen.insert(app.path.lowercased()).inserted
                else { return nil }
                app.manual = true
                app.filtered = false
                return app
            }
            for item in items {
                let u = URL(fileURLWithPath: item.path, isDirectory: true)
                if !customAppURLs.contains(where: { $0.standardizedFileURL.path.lowercased() == item.path.lowercased() }) {
                    customAppURLs.append(u)
                }
            }
            next.merge(items, scopes: items.map(\.path))
            added = items.compactMap { app in
                next.records.values.first { $0.available && $0.path.lowercased() == app.path.lowercased() }?.id
            }

        case .removeCustom(let urls):
            let targets = Set(urls.flatMap { url -> [String] in
                var list = [
                    url.standardizedFileURL.path.lowercased(),
                    AppDiscovery.canonicalFileURL(url).path.lowercased()
                ]
                if let resolved = AppDiscovery.resolveBundleURL(url) {
                    list.append(resolved.path.lowercased())
                }
                return list
            })
            customAppURLs.removeAll {
                targets.contains($0.standardizedFileURL.path.lowercased())
                    || targets.contains(AppDiscovery.canonicalFileURL($0).path.lowercased())
            }
            let activeRoots = roots.map(\.path)
            for item in next.records.values where targets.contains(item.path.lowercased()) {
                next.records[item.id]?.manual = false
                let coveredByRoot = activeRoots.contains { AppDiscovery.includes($0, item.path) }
                if coveredByRoot, let refreshed = AppDiscovery.read(URL(fileURLWithPath: item.path), allowExternalLocation: false) {
                    var kept = refreshed
                    kept.id = item.id
                    kept.manual = false
                    kept.restored = item.restored
                    kept.iconRevision = item.iconRevision
                    next.records[item.id] = kept
                } else {
                    next.records[item.id]?.available = false
                }
            }

        case .refresh(let id):
            guard let record = next.records[id] else { return nil }
            let url = URL(fileURLWithPath: record.path)
            var scanned = AppDiscovery.scan([url], allowExternalRoots: record.manual)
            if record.manual {
                for i in scanned.indices {
                    scanned[i].manual = true
                    scanned[i].filtered = false
                }
            }
            next.merge(scanned, scopes: [record.path])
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
