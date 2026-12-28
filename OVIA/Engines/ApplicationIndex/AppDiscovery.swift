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

    // Identity survives a rename on the same volume, symlink canonicalization, or replacement at a known path.
    // A matching bundle ID alone cannot distinguish two simultaneously installed versions.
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
            let canonicalized: AppRecord? = {
                guard identity == nil, replaced == nil else { return nil }
                return old.first { candidate in
                    guard !claimed.contains(candidate.id),
                          candidate.bundleID == app.bundleID,
                          !files.contains(candidate.fileID),
                          let resolved = AppDiscovery.resolveBundleURL(URL(fileURLWithPath: candidate.path))
                    else { return false }
                    return resolved.path == app.path
                }
            }()
            if let previous = identity ?? replaced ?? canonicalized {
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
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
        URL(fileURLWithPath: "/System/Library/CoreServices/Applications"),
        URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    ]

    private static let maxDirectoryDepth = 5

    private static let systemLaunchers: Set<String> = [
        "com.apple.siri.launcher",
        "com.apple.SystemProfiler",
        "com.apple.screenshot.launcher",
        "com.apple.backup.launcher",
        "com.apple.exposelauncher",
        "com.apple.apps.launcher"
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

    /// Checks whether an entry discovered inside a scan root is allowed to be inspected,
    /// permitting leaf symbolic links or Finder aliases whose parent directory is permitted.
    private static func permittedDiscoveryEntry(_ url: URL) -> Bool {
        guard url.isFileURL,
              !url.pathComponents.contains(where: { $0 == ".." || $0 == "." }),
              !excluded.contains(url.lastPathComponent.lowercased())
        else { return false }
        if permitted(url) { return true }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        let isLink = (info.st_mode & S_IFMT) == S_IFLNK
        let isAlias = (info.st_mode & S_IFMT) == S_IFREG
            && ((try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true)
        guard isLink || isAlias else { return false }
        return permitted(url.deletingLastPathComponent())
    }

    private static func normalizeSystemDataPrefix(_ path: String) -> String {
        let dataPrefix = "/System/Volumes/Data"
        if includes(dataPrefix, path), path.count > dataPrefix.count {
            let stripped = String(path.dropFirst(dataPrefix.count))
            var st = stat()
            if stat(stripped, &st) == 0 {
                return stripped
            }
        }
        return path
    }

    /// Computes a canonical physical file URL using POSIX `realpath` (preserving `/private/var/...`
    /// without Foundation's `/var` contraction) while stripping `/System/Volumes/Data` firmlinks.
    static func canonicalFileURL(_ url: URL) -> URL {
        let raw = url.standardizedFileURL.path
        if let ptr = realpath(raw, nil) {
            let resolved = String(cString: ptr)
            free(ptr)
            return URL(fileURLWithPath: normalizeSystemDataPrefix(resolved))
        }
        // If leaf no longer exists on disk, canonicalize the deepest existing ancestor.
        var tail = [String]()
        var cursor = url.standardizedFileURL
        while cursor.path != "/" && !cursor.path.isEmpty {
            tail.append(cursor.lastPathComponent)
            cursor.deleteLastPathComponent()
            if let ptr = realpath(cursor.path, nil) {
                let base = normalizeSystemDataPrefix(String(cString: ptr))
                free(ptr)
                var rebuilt = URL(fileURLWithPath: base, isDirectory: true)
                for part in tail.reversed() {
                    rebuilt.appendPathComponent(part)
                }
                return rebuilt
            }
        }
        return URL(fileURLWithPath: normalizeSystemDataPrefix(raw))
    }

    /// Resolves a direct `.app` directory, a POSIX symlink to an `.app`, or a Finder Alias file
    /// to its canonical on-disk `.app` bundle URL without mounting remote volumes or showing UI.
    static func resolveBundleURL(_ url: URL) -> URL? {
        guard url.isFileURL,
              !url.pathComponents.contains(where: { $0 == ".." || $0 == "." })
        else { return nil }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let mode = info.st_mode & S_IFMT
        let candidate: URL
        if mode == S_IFLNK {
            if let bookmarked = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) {
                candidate = canonicalFileURL(bookmarked)
            } else {
                candidate = canonicalFileURL(url)
            }
        } else if mode == S_IFREG {
            guard (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true,
                  let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
            else { return nil }
            candidate = canonicalFileURL(target)
        } else if mode == S_IFDIR {
            candidate = canonicalFileURL(url)
        } else {
            return nil
        }
        var targetInfo = stat()
        guard stat(candidate.path, &targetInfo) == 0,
              (targetInfo.st_mode & S_IFMT) == S_IFDIR,
              candidate.pathExtension.lowercased() == "app"
        else { return nil }
        return candidate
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

    static func scan(_ scopes: [URL], allowExternalRoots: Bool = false) -> [AppRecord] {
        var visitedInputs = Set<String>()
        var seenCanonicalPaths = Set<String>()
        var seenPathAndBundle = Set<String>()
        var found: [AppRecord] = []

        func visit(_ url: URL, allowExternal: Bool) {
            let inputKey = url.standardizedFileURL.path
            guard visitedInputs.insert(inputKey).inserted,
                  let record = read(url, allowExternalLocation: allowExternal)
            else { return }
            let canonicalPathKey = record.path.lowercased()
            let bundleDedupeKey = "\(canonicalPathKey)|\(record.bundleID.lowercased())"
            guard seenCanonicalPaths.insert(canonicalPathKey).inserted,
                  seenPathAndBundle.insert(bundleDedupeKey).inserted
            else { return }
            found.append(record)
        }

        for root in scopes {
            let values = try? root.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey])
            let isDirectLeaf = root.pathExtension.lowercased() == "app"
                || values?.isAliasFile == true
            if isDirectLeaf {
                if allowExternalRoots || permittedDiscoveryEntry(root) {
                    visit(root, allowExternal: allowExternalRoots)
                }
                continue
            }
            guard allowExternalRoots || permitted(root) else { continue }
            guard let entries = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in entries {
                if entries.level > maxDirectoryDepth {
                    entries.skipDescendants()
                    continue
                }
                if excluded.contains(url.lastPathComponent.lowercased()) {
                    entries.skipDescendants()
                    continue
                }
                if url.pathExtension.lowercased() == "app" {
                    entries.skipDescendants()
                    visit(url, allowExternal: allowExternalRoots)
                    continue
                }
                let entryValues = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey])
                if entryValues?.isSymbolicLink == true || entryValues?.isAliasFile == true {
                    entries.skipDescendants()
                    if let resolved = resolveBundleURL(url), resolved.pathExtension.lowercased() == "app" {
                        visit(url, allowExternal: allowExternalRoots)
                    }
                }
            }
        }
        return found
    }

    private struct BundleMetadataLayout {
        let info: [String: Any]
        let executableDirs: [URL]
        let resourceDirs: [URL]
        let requiresMacOSExecutableBit: Bool
    }

    /// Loads `Info.plist` following the fallback chain:
    /// `Contents/Info.plist` -> `WrappedBundle/Info.plist` -> `Wrapper/*.app/Info.plist` -> root `Info.plist`.
    private static func loadBundleMetadata(for bundleURL: URL) -> BundleMetadataLayout? {
        let contents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        if let info = bundleDictionary(at: contents.appendingPathComponent("Info.plist"), root: bundleURL) {
            return BundleMetadataLayout(
                info: info,
                executableDirs: [contents.appendingPathComponent("MacOS", isDirectory: true)],
                resourceDirs: [contents.appendingPathComponent("Resources", isDirectory: true)],
                requiresMacOSExecutableBit: true
            )
        }

        let wrapped = bundleURL.appendingPathComponent("WrappedBundle", isDirectory: true)
        if let info = bundleDictionary(at: wrapped.appendingPathComponent("Info.plist"), root: bundleURL) {
            let resolvedWrapped = wrapped.resolvingSymlinksInPath().standardizedFileURL
            return BundleMetadataLayout(
                info: info,
                executableDirs: [resolvedWrapped, wrapped],
                resourceDirs: [resolvedWrapped, wrapped],
                requiresMacOSExecutableBit: false
            )
        }

        let wrapperDir = bundleURL.appendingPathComponent("Wrapper", isDirectory: true)
        if let children = try? FileManager.default.contentsOfDirectory(at: wrapperDir, includingPropertiesForKeys: nil) {
            let innerApps = children
                .filter { $0.pathExtension.lowercased() == "app" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for inner in innerApps {
                let candidates = [
                    inner.appendingPathComponent("Info.plist"),
                    inner.appendingPathComponent("Contents/Info.plist")
                ]
                for candidate in candidates {
                    if let info = bundleDictionary(at: candidate, root: bundleURL) {
                        let resolvedInner = inner.resolvingSymlinksInPath().standardizedFileURL
                        return BundleMetadataLayout(
                            info: info,
                            executableDirs: [
                                resolvedInner,
                                resolvedInner.appendingPathComponent("Contents/MacOS", isDirectory: true)
                            ],
                            resourceDirs: [
                                resolvedInner,
                                resolvedInner.appendingPathComponent("Contents/Resources", isDirectory: true)
                            ],
                            requiresMacOSExecutableBit: false
                        )
                    }
                }
            }
        }

        if let info = bundleDictionary(at: bundleURL.appendingPathComponent("Info.plist"), root: bundleURL) {
            return BundleMetadataLayout(
                info: info,
                executableDirs: [bundleURL, contents.appendingPathComponent("MacOS", isDirectory: true)],
                resourceDirs: [bundleURL, contents.appendingPathComponent("Resources", isDirectory: true)],
                requiresMacOSExecutableBit: false
            )
        }

        return nil
    }

    static func read(_ url: URL, allowExternalLocation: Bool = false) -> AppRecord? {
        guard url.isFileURL else { return nil }
        // Never accept helper bundles nested inside another `.app` package (e.g. `.app/Contents/...`).
        guard !url.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else {
            return nil
        }
        if !allowExternalLocation {
            guard permittedDiscoveryEntry(url) else { return nil }
        }
        guard let canonicalURL = resolveBundleURL(url),
              !canonicalURL.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }),
              let layout = loadBundleMetadata(for: canonicalURL)
        else { return nil }

        let info = layout.info
        let type = info["CFBundlePackageType"] as? String ?? "APPL"
        let isFinder = type == "FNDR" && canonicalURL.path == "/System/Library/CoreServices/Finder.app"
            && info["CFBundleIdentifier"] as? String == "com.apple.finder"
        let isPasswords = type == "XPC!" && canonicalURL.path == "/System/Applications/Passwords.app"
            && info["CFBundleIdentifier"] as? String == "com.apple.Passwords"
        guard type == "APPL" || isFinder || isPasswords else { return nil }

        if layout.requiresMacOSExecutableBit {
            guard let binary = info["CFBundleExecutable"] as? String, !binary.isEmpty,
                  !binary.contains("/"), binary != ".", binary != "..",
                  hasValidExecutable(named: binary, in: layout.executableDirs, bundleRoot: canonicalURL, requireExecBit: true)
            else { return nil }
        } else if let binary = info["CFBundleExecutable"] as? String, !binary.isEmpty {
            guard !binary.contains("/"), binary != ".", binary != "..",
                  hasValidExecutable(named: binary, in: layout.executableDirs, bundleRoot: canonicalURL, requireExecBit: false)
            else { return nil }
        }

        let rawID = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mainBundleCanonical = canonicalFileURL(URL(fileURLWithPath: Bundle.main.bundlePath)).path
        if (!rawID.isEmpty && rawID == Bundle.main.bundleIdentifier) || canonicalURL.path == mainBundleCanonical {
            return nil
        }
        // Fallback to normalized canonical path when CFBundleIdentifier is absent so valid apps are never dropped.
        let identifier = rawID.isEmpty ? canonicalURL.path : rawID

        let filename = canonicalURL.deletingPathExtension().lastPathComponent
        let displayed = FileManager.default.displayName(atPath: canonicalURL.path)
        let trimmedDisplay = displayed.lowercased().hasSuffix(".app") ? String(displayed.dropLast(4)) : displayed
        let fallbackName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? filename
        let name = trimmedDisplay.isEmpty ? (fallbackName.isEmpty ? filename : fallbackName) : trimmedDisplay

        var app = AppRecord(path: canonicalURL.path, name: name, bundleID: identifier)
        let attrs = try? canonicalURL.resourceValues(forKeys: [
            .addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey, .volumeUUIDStringKey
        ])
        if let volume = attrs?.volumeUUIDString,
           let inode = try? FileManager.default.attributesOfItem(atPath: canonicalURL.path)[.systemFileNumber] as? NSNumber {
            app.fileID = "\(volume):\(inode)"
        }
        app.system = canonicalURL.path.hasPrefix("/System/") || canonicalURL.path == "/Applications/Safari.app"
        app.installed = attrs?.addedToDirectoryDate ?? attrs?.creationDate
        app.modified = attrs?.contentModificationDate
        app.version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        app.category = info["LSApplicationCategoryType"] as? String

        func flag(_ key: String) -> Bool {
            if let number = info[key] as? NSNumber { return number.boolValue }
            return (info[key] as? NSString)?.boolValue ?? false
        }

        // Top-level menu bar apps (`LSUIElement = true`) in `/Applications`, `~/Applications`, or user roots
        // are full user applications and must NOT be filtered out. Only filter pure headless daemons
        // (`LSBackgroundOnly = true`), Apple-hidden system daemons (`LSDefaultSystemHidden`), and
        // internal `/System/` UIElement agents that are not user-facing system launchers.
        let isHiddenSystemAgent = app.system && flag("LSUIElement") && !systemLaunchers.contains(rawID)
        app.filtered = flag("LSBackgroundOnly") || isHiddenSystemAgent

        var names = [
            filename,
            url.deletingPathExtension().lastPathComponent,
            info["CFBundleName"] as? String,
            info["CFBundleDisplayName"] as? String
        ].compactMap { $0 }
        for resDir in layout.resourceDirs {
            for language in ["zh_CN", "zh-Hans", "zh-Hans-CN", "zh-Hant", "en", "Base"] {
                let table = resDir.appendingPathComponent("\(language).lproj/InfoPlist.strings")
                if let localized = bundleDictionary(at: table, root: canonicalURL),
                   let alternate = (localized["CFBundleDisplayName"] ?? localized["CFBundleName"]) as? String {
                    names.append(alternate)
                }
            }
        }
        app.alternateNames = Set(names).subtracting([app.name, ""]).sorted()
        return app
    }

    private static func hasValidExecutable(named binary: String,
                                           in dirs: [URL],
                                           bundleRoot: URL,
                                           requireExecBit: Bool) -> Bool {
        for dir in dirs {
            let candidate = dir.appendingPathComponent(binary, isDirectory: false)
            let resolved = canonicalFileURL(candidate)
            guard includes(bundleRoot.path, resolved.path) else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            if !requireExecBit || FileManager.default.isExecutableFile(atPath: resolved.path) {
                return true
            }
        }
        return false
    }

    private static func bundleDictionary(at url: URL, root: URL) -> [String: Any]? {
        let resolved = canonicalFileURL(url)
        guard includes(root.path, resolved.path),
              let data = try? Data(contentsOf: resolved)
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}
