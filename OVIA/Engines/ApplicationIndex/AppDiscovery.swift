import Foundation

struct AppRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    var path: String
    var name: String
    var bundleID: String
    var available = true
    var system = false
    var filtered = false
    var installed: Date?
    var fileID = ""
    var version = ""
    var modified: Date?
    var manual = false
    var restored = false
    var alternateNames: [String] = []
    var iconRevision = 0
    var category: String?
}

struct CatalogSnapshot: Codable, Equatable {
    var schemaVersion = 1
    var records: [UUID: AppRecord] = [:]

    // Identity survives a rename on the same volume, or replacement at a known path.
    // A matching bundle ID alone cannot distinguish two installed versions.
    mutating func merge(_ discovered: [AppRecord], scopes: [String]) {
        let old = records.values
        let byPath = Dictionary(grouping: old, by: \.path)
        let byFile = Dictionary(grouping: old, by: \.fileID)
        let files = Set(discovered.map(\.fileID)).subtracting([""])
        var claimed = Set<UUID>()
        for entry in old where entry.available && scopes.contains(where: { AppDiscovery.includes($0, entry.path) }) {
            records[entry.id]?.available = false
        }
        for var app in discovered {
            let identity = app.fileID.isEmpty ? nil : byFile[app.fileID]?.first { $0.bundleID == app.bundleID }
            let replaced = byPath[app.path]?.first {
                $0.bundleID == app.bundleID && !files.contains($0.fileID)
            }
            if let previous = identity ?? replaced {
                guard claimed.insert(previous.id).inserted else { continue }
                app.id = previous.id
                app.manual = app.manual || previous.manual
                app.restored = previous.restored
                app.iconRevision = previous.iconRevision
                if previous.path != app.path { app.installed = previous.installed ?? app.installed }
            }
            if app.restored || app.manual { app.filtered = false }
            records[app.id] = app
        }
    }
}

enum AppDiscovery {
    static let defaults: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        // Directory enumeration can omit Safari's system Cryptex link.
        URL(fileURLWithPath: "/Applications/Safari.app"),
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
        URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    ]

    static func includes(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    private static let excluded: Set<String> = [
        "projects", "deriveddata", "node_modules", "build", ".git", ".build", "repositories"
    ]

    static func permitted(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard !includes(path.lowercased(), (home + "/Documents/Projects").lowercased()),
              !["/", "/system", "/volumes", "/users", "/library", "/private", "/system/volumes/data"].contains(path.lowercased()),
              !url.pathComponents.contains(where: { excluded.contains($0.lowercased()) || $0 == ".." || $0 == "." })
        else { return false }
        // Inspect each ancestor before entering it. Resolving an untrusted path first
        // would already follow a link into a directory the user did not authorize.
        var candidate = ""
        for component in url.pathComponents.dropFirst() {
            candidate += "/" + component
            var info = stat()
            if lstat(candidate, &info) != 0 { return errno == ENOENT }
            if info.st_mode & S_IFMT == S_IFLNK {
                guard candidate == "/Applications/Safari.app",
                      (try? FileManager.default.destinationOfSymbolicLink(atPath: candidate)) ==
                        "../System/Cryptexes/App/System/Applications/Safari.app" else { return false }
            }
        }
        return true
    }

    static func scopeForEvent(_ path: String, roots: [String]) -> String? {
        let data = "/System/Volumes/Data"
        let normalized = includes(data, path) ? String(path.dropFirst(data.count)) : path
        guard roots.contains(where: { includes($0, normalized) }) else { return nil }
        let components = normalized.split(separator: "/")
        if let boundary = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) {
            return "/" + components[...boundary].joined(separator: "/")
        }
        return normalized
    }

    static func scan(_ scopes: [URL]) -> [AppRecord] {
        var seen = Set<String>()
        var found: [AppRecord] = []
        func visit(_ url: URL) {
            guard seen.insert(url.path).inserted, let record = read(url) else { return }
            found.append(record)
        }
        for root in scopes where permitted(root) {
            if root.pathExtension.lowercased() == "app" {
                visit(root)
                continue
            }
            guard let entries = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in entries {
                if url.pathExtension.lowercased() == "app" {
                    entries.skipDescendants()
                    visit(url)
                } else if excluded.contains(url.lastPathComponent.lowercased()) || (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    entries.skipDescendants()
                }
            }
        }
        return found
    }

    static func read(_ url: URL) -> AppRecord? {
        guard permitted(url), url.pathExtension.lowercased() == "app",
              !url.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") })
        else { return nil }

        let contents = url.appendingPathComponent("Contents")
        let plist = contents.appendingPathComponent("Info.plist")
        guard let info = dictionary(at: plist) else { return nil }
        let type = info["CFBundlePackageType"] as? String ?? "APPL"
        let isFinder = type == "FNDR" && url.path == "/System/Library/CoreServices/Finder.app"
            && info["CFBundleIdentifier"] as? String == "com.apple.finder"
        let isPasswords = type == "XPC!" && url.path == "/System/Applications/Passwords.app"
            && info["CFBundleIdentifier"] as? String == "com.apple.Passwords"
        guard type == "APPL" || isFinder || isPasswords,
              let binary = info["CFBundleExecutable"] as? String, !binary.isEmpty,
              !binary.contains("/"), binary != ".", binary != "..",
              permitted(contents.appendingPathComponent("MacOS").appendingPathComponent(binary)),
              FileManager.default.isExecutableFile(atPath: contents.appendingPathComponent("MacOS").appendingPathComponent(binary).path)
        else { return nil }

        let identifier = info["CFBundleIdentifier"] as? String ?? ""
        if identifier == Bundle.main.bundleIdentifier || url.path == Bundle.main.bundlePath { return nil }
        let filename = url.deletingPathExtension().lastPathComponent
        let displayed = FileManager.default.displayName(atPath: url.path)
        let name = displayed.lowercased().hasSuffix(".app") ? String(displayed.dropLast(4)) : displayed
        var app = AppRecord(path: url.path, name: name.isEmpty ? filename : name, bundleID: identifier)
        let attrs = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey, .volumeUUIDStringKey])
        if let volume = attrs?.volumeUUIDString,
           let inode = try? FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber {
            app.fileID = "\(volume):\(inode)"
        }
        app.system = url.path.hasPrefix("/System/") || url.path == "/Applications/Safari.app"
        app.installed = attrs?.addedToDirectoryDate ?? attrs?.creationDate
        app.modified = attrs?.contentModificationDate
        app.version = info["CFBundleVersion"] as? String ?? ""
        app.category = info["LSApplicationCategoryType"] as? String
        func flag(_ key: String) -> Bool {
            if let number = info[key] as? NSNumber { return number.boolValue }
            return (info[key] as? NSString)?.boolValue ?? false
        }
        // These user-facing launchers also declare LSUIElement on current macOS.
        let launcher = app.system && ["com.apple.siri.launcher", "com.apple.SystemProfiler",
                                     "com.apple.screenshot.launcher", "com.apple.backup.launcher",
                                     "com.apple.exposelauncher"].contains(identifier)
        let lower = filename.lowercased()
        app.filtered = flag("LSBackgroundOnly") || (flag("LSUIElement") && !launcher)
            || lower.hasSuffix(" helper") || identifier.lowercased().hasSuffix(".helper")
            || lower.hasPrefix("uninstall ") || lower.hasSuffix(" uninstaller")
            || lower == "uninstaller" || lower.hasSuffix("卸载器") || lower.hasPrefix("卸载 ")

        var names = [filename, info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String].compactMap { $0 }
        for language in ["zh_CN", "zh-Hans", "en"] {
            let table = contents.appendingPathComponent("Resources/\(language).lproj/InfoPlist.strings")
            if let localized = dictionary(at: table),
               let alternate = (localized["CFBundleDisplayName"] ?? localized["CFBundleName"]) as? String {
                names.append(alternate)
            }
        }
        app.alternateNames = Set(names).subtracting([app.name, ""]).sorted()
        return app
    }

    private static func dictionary(at url: URL) -> [String: Any]? {
        guard permitted(url), let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
