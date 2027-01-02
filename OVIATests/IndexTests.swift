import XCTest
@testable import OVIA

final class IndexTests: XCTestCase {
    private func app(_ path: String, identity: String, name: String = "访达") -> AppRecord {
        var item = AppRecord(path: path, name: name, bundleID: "test.suite")
        item.fileID = identity
        return item
    }

    func testStableIdentityAndOfflineVersions() throws {
        let current = app("/Apps/One.app", identity: "volume:1")
        let older = app("/Apps/Two.app", identity: "volume:2")
        var catalog = CatalogSnapshot()
        catalog.merge([current, older], scopes: ["/Apps"])
        XCTAssertEqual(catalog.records.count, 2)
        catalog.merge([app("/Apps/Renamed.app", identity: "volume:1")], scopes: ["/Apps"])
        XCTAssertEqual(catalog.records[current.id]?.path, "/Apps/Renamed.app")
        XCTAssertEqual(catalog.records[older.id]?.available, false)
        catalog.merge([app("/Apps/Two.app", identity: "volume:3")], scopes: ["/Apps/Two.app"])
        XCTAssertEqual(catalog.records[older.id]?.available, true)
        XCTAssertEqual(catalog.records[current.id]?.available, true)
        XCTAssertEqual(catalog.records.count, 2)
        let bytes = try JSONEncoder().encode(catalog)
        XCTAssertEqual(try JSONDecoder().decode(CatalogSnapshot.self, from: bytes), catalog)
    }

    func testSearchAndAliases() {
        let mail = app("/Apps/Mail.app", identity: "1", name: "邮件")
        let calendar = app("/Apps/Calendar.app", identity: "2", name: "日历")
        var results = SearchIndex(records: [calendar, mail])
        for term in ["邮", "YOUJIAN", "yj", "maiL", "ml"] {
            XCTAssertEqual(results.find(term, aliases: [:]), [mail.id])
        }
        XCTAssertEqual(results.find("日历", aliases: [mail.id: "日历扩展"]), [calendar.id, mail.id])
        XCTAssertEqual(results.find("xj", aliases: [mail.id: "信件"]), [mail.id])
        XCTAssertTrue(results.find("xj", aliases: [:]).isEmpty)
    }

    func testSystemFinderPackage() throws {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        XCTAssertTrue(AppDiscovery.defaults.contains(url))
        let finder = try XCTUnwrap(AppDiscovery.read(url))
        XCTAssertEqual(finder.bundleID, "com.apple.finder")
        XCTAssertFalse(finder.filtered)
    }

    func testRealApplicationMetadata() throws {
        let source = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let item = try XCTUnwrap(AppDiscovery.read(source))
        XCTAssertEqual(item.bundleID, "com.apple.calculator")
        XCTAssertTrue(item.system)
        XCTAssertFalse(item.filtered)
        XCTAssertFalse(item.name.isEmpty)
        XCTAssertNil(AppDiscovery.read(URL(fileURLWithPath: "/System/Applications")))
    }

    func testRestrictedRootsAndNestedUpdates() {
        for path in ["/", "/Applications/Projects", "/Users/example/Documents/PROJECTS/Hidden/Subfolder",
                     "/System/Volumes/Data/Users/example/Documents/Projects", "/Applications/Other/../Projects",
                     "/var/tmp/ExcludedByParentLink"] {
            XCTAssertFalse(AppDiscovery.permitted(URL(fileURLWithPath: path, isDirectory: true)), path)
        }
        XCTAssertTrue(AppDiscovery.permitted(URL(fileURLWithPath: "/Applications")))
        let item = "/System/Volumes/Data/Applications/One.app/Contents/Helpers/Inner.app"
        XCTAssertEqual(AppDiscovery.scopeForEvent(item, roots: ["/Applications"]), "/Applications/One.app")
        XCTAssertNil(AppDiscovery.scopeForEvent("/Applications Other/One.app", roots: ["/Applications"]))
    }

    func testOfflineDoesNotRemoveRecords() {
        let entry = app("/Volumes/External/Test.app", identity: "external:1")
        var catalog = CatalogSnapshot()
        catalog.merge([entry], scopes: ["/Volumes/External"])
        catalog.merge([], scopes: ["/Volumes/External"])
        XCTAssertEqual(catalog.records.count, 1)
        XCTAssertEqual(catalog.records[entry.id]?.available, false)
        catalog.merge([app(entry.path, identity: entry.fileID)], scopes: ["/Volumes/External"])
        XCTAssertEqual(catalog.records[entry.id]?.available, true)
        XCTAssertEqual(catalog.records.count, 1)
    }

    func testCorruptCatalogKeepsIdentityAndRefusesFutureSchema() throws {
        let root = TestPaths.unique("Index")
        let catalog = CatalogStorage(directory: root)
        _ = try catalog.open()
        let app = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let id = try XCTUnwrap(catalog.process(.add([app, app]))?.added.first)
        let file = root.appendingPathComponent("Applications.json")
        try Data("bad-json".utf8).write(to: file, options: .atomic)
        let recovered = try XCTUnwrap(CatalogStorage(directory: root).open())
        XCTAssertEqual(recovered.records[id]?.manual, true)
        XCTAssertEqual(recovered.records.count, 1)
        let data = Data(#"{"schemaVersion":99,"replacedRecordFormat":true}"#.utf8)
        try data.write(to: file, options: .atomic)
        XCTAssertThrowsError(try CatalogStorage(directory: root).open())
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    private func writeMockMacApp(at appURL: URL,
                                 bundleID: String?,
                                 executable: String = "MockExec",
                                 displayName: String? = nil,
                                 uiElement: Bool = false,
                                 backgroundOnly: Bool = false) throws {
        let fm = FileManager.default
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": executable,
            "CFBundleName": displayName ?? appURL.deletingPathExtension().lastPathComponent,
            "CFBundleShortVersionString": "1.0"
        ]
        if let bundleID { plist["CFBundleIdentifier"] = bundleID }
        if let displayName { plist["CFBundleDisplayName"] = displayName }
        if uiElement { plist["LSUIElement"] = true }
        if backgroundOnly { plist["LSBackgroundOnly"] = true }
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        let execURL = macos.appendingPathComponent(executable)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
    }

    private func writeMockWrappedIOSApp(at appURL: URL,
                                        innerAppName: String,
                                        bundleID: String?,
                                        executable: String,
                                        displayName: String,
                                        includeWrappedSymlink: Bool = true) throws {
        let fm = FileManager.default
        let innerApp = appURL
            .appendingPathComponent("Wrapper", isDirectory: true)
            .appendingPathComponent("\(innerAppName).app", isDirectory: true)
        try fm.createDirectory(at: innerApp, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": executable,
            "CFBundleName": innerAppName,
            "CFBundleDisplayName": displayName,
            "CFBundleShortVersionString": "2.4.0"
        ]
        if let bundleID { plist["CFBundleIdentifier"] = bundleID }
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: innerApp.appendingPathComponent("Info.plist"))
        let execURL = innerApp.appendingPathComponent(executable)
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        if includeWrappedSymlink {
            try fm.createSymbolicLink(
                atPath: appURL.appendingPathComponent("WrappedBundle").path,
                withDestinationPath: "Wrapper/\(innerAppName).app"
            )
        }
    }

    func testDiscoveryCoversWrappedIOSBundlesMenuBarAppsSymlinksAliasesAndFiltersDaemonsAndHelpers() throws {
        let fm = FileManager.default
        let workspaceDir = AppDiscovery.canonicalFileURL(TestPaths.unique("ScanCoverage"))
        defer { try? fm.removeItem(at: workspaceDir) }

        let scanRoot = workspaceDir.appendingPathComponent("Applications", isDirectory: true)
        let externalStore = workspaceDir.appendingPathComponent("Caskroom", isDirectory: true)
        try fm.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: externalStore, withIntermediateDirectories: true)

        // 1. iOS WrappedBundle structure (`*.app/WrappedBundle -> Wrapper/*.app`)
        let rednoteURL = scanRoot.appendingPathComponent("rednote.app", isDirectory: true)
        try writeMockWrappedIOSApp(at: rednoteURL,
                                   innerAppName: "discover",
                                   bundleID: "com.mock.rednote",
                                   executable: "discover",
                                   displayName: "小红书",
                                   includeWrappedSymlink: true)

        // 2. iOS Wrapper/*.app fallback without WrappedBundle symlink
        let wrapperOnlyURL = scanRoot.appendingPathComponent("Xiaomi Home.app", isDirectory: true)
        try writeMockWrappedIOSApp(at: wrapperOnlyURL,
                                   innerAppName: "MiHome",
                                   bundleID: "com.mock.mihome",
                                   executable: "MiHome",
                                   displayName: "米家",
                                   includeWrappedSymlink: false)

        // 3. Valid app without CFBundleIdentifier -> falls back to canonical path, never dropped
        let noIDURL = scanRoot.appendingPathComponent("MissingIDTool.app", isDirectory: true)
        try writeMockMacApp(at: noIDURL, bundleID: nil, executable: "MissingIDTool")

        // 4. Top-level menu bar app (`LSUIElement = true`) + nested helper inside `.app/Contents/Helpers/`
        let menuBarURL = scanRoot.appendingPathComponent("Paste.app", isDirectory: true)
        try writeMockMacApp(at: menuBarURL, bundleID: "com.mock.paste", executable: "Paste", uiElement: true)
        let nestedHelperURL = menuBarURL.appendingPathComponent("Contents/Helpers/Paste Helper.app", isDirectory: true)
        try writeMockMacApp(at: nestedHelperURL, bundleID: "com.mock.paste.helper", executable: "PasteHelper", uiElement: true)
        XCTAssertNil(AppDiscovery.read(nestedHelperURL), "Nested helper inside .app/Contents/ must never be accepted")

        // 5. Pure headless background daemon (`LSBackgroundOnly = true`) -> marked filtered
        let daemonURL = scanRoot.appendingPathComponent("PureDaemon.app", isDirectory: true)
        try writeMockMacApp(at: daemonURL, bundleID: "com.mock.daemon", executable: "PureDaemon", backgroundOnly: true)

        // 6. Symlink & Finder Alias in nested user subfolder pointing to the same external `.app` -> resolved & deduplicated
        let externalAppURL = externalStore.appendingPathComponent("RealHub.app", isDirectory: true)
        try writeMockMacApp(at: externalAppURL, bundleID: "com.mock.ghub", executable: "RealHub", uiElement: true)
        let subFolder = scanRoot.appendingPathComponent("Web & Brew Apps", isDirectory: true)
        try fm.createDirectory(at: subFolder, withIntermediateDirectories: true)
        let symlinkURL = subFolder.appendingPathComponent("RealHub.app")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: externalAppURL)
        let aliasURL = subFolder.appendingPathComponent("RealHub Alias")
        let bookmark = try externalAppURL.bookmarkData(options: .suitableForBookmarkFile,
                                                       includingResourceValuesForKeys: nil,
                                                       relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: aliasURL)

        let discovered = AppDiscovery.scan([scanRoot])
        let visible = discovered.filter { !$0.filtered }
        let filtered = discovered.filter(\.filtered)

        let visibleBundleIDs = Set(visible.map(\.bundleID))
        XCTAssertTrue(visibleBundleIDs.contains("com.mock.rednote"), "WrappedBundle iOS app must be discovered")
        XCTAssertTrue(visibleBundleIDs.contains("com.mock.mihome"), "Wrapper/*.app iOS app must be discovered")
        XCTAssertTrue(visibleBundleIDs.contains(noIDURL.path), "Missing bundleIdentifier must fallback to canonical path")
        XCTAssertTrue(visibleBundleIDs.contains("com.mock.paste"), "Top-level LSUIElement menu bar app must NOT be filtered")
        XCTAssertTrue(visibleBundleIDs.contains("com.mock.ghub"), "Symlinked/aliased app must be discovered")
        XCTAssertFalse(discovered.contains { $0.bundleID == "com.mock.paste.helper" }, "Nested helper inside .app/Contents/ must be excluded")

        // Verify symlink + Finder Alias pointing to the same `.app` deduplicate cleanly to 1 record
        XCTAssertEqual(discovered.filter { $0.bundleID == "com.mock.ghub" }.count, 1)
        XCTAssertEqual(discovered.first { $0.bundleID == "com.mock.ghub" }?.path, externalAppURL.path)

        // Verify pure LSBackgroundOnly daemon is filtered out from visible apps
        XCTAssertEqual(filtered.map(\.bundleID), ["com.mock.daemon"])

        // Verify WrappedBundle alternate display name is indexed for search
        let rednoteRecord = try XCTUnwrap(visible.first { $0.bundleID == "com.mock.rednote" })
        XCTAssertTrue(rednoteRecord.name == "rednote" || rednoteRecord.name == "小红书")
        var search = SearchIndex(records: visible)
        XCTAssertTrue(search.find("小红书", aliases: [:]).contains(rednoteRecord.id))
    }

    @MainActor
    func testCustomAppLifecycleAddPersistReloadRefreshAndRemoveWithoutDeletingOriginal() async throws {
        let fm = FileManager.default
        let sandbox = AppDiscovery.canonicalFileURL(TestPaths.unique("CustomAppFlow"))
        defer { try? fm.removeItem(at: sandbox) }

        let sessionDir = sandbox.appendingPathComponent("SessionData", isDirectory: true)
        // Include `build` in path to verify custom apps inside developer build folders work seamlessly
        let devFolder = sandbox.appendingPathComponent("Developer/build/Release", isDirectory: true)
        let downloadsFolder = sandbox.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: devFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)

        let customStudioURL = devFolder.appendingPathComponent("CustomStudio.app", isDirectory: true)
        let tempToolURL = downloadsFolder.appendingPathComponent("TempTool.app", isDirectory: true)
        try writeMockMacApp(at: customStudioURL, bundleID: "com.custom.studio", executable: "CustomStudio")
        try writeMockWrappedIOSApp(at: tempToolURL,
                                   innerAppName: "TempInner",
                                   bundleID: "com.custom.temptool",
                                   executable: "TempInner",
                                   displayName: "TempTool")

        // 1. Start session and wait for initial scan
        let session = Session(directory: sessionDir)
        session.start()
        for _ in 0..<100 where !session.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(session.index.ready)
        let baselinePagesCount = session.state.active.pages.count
        let baselineFirstPage = session.state.active.pages.first

        // 2. Add custom `.app` bundles -> persisted in `prefs.customApps`, immediately searchable & placed on launcher
        var addedIDs: [UUID] = []
        let addDone = expectation(description: "addCustomApps")
        session.addCustomApps([customStudioURL, tempToolURL]) { ids in
            addedIDs = ids
            addDone.fulfill()
        }
        await fulfillment(of: [addDone], timeout: 5.0)
        XCTAssertEqual(addedIDs.count, 2)

        let studioID = try XCTUnwrap(session.index.records.values.first { $0.bundleID == "com.custom.studio" }?.id)
        let tempID = try XCTUnwrap(session.index.records.values.first { $0.bundleID == "com.custom.temptool" }?.id)
        XCTAssertEqual(session.index.records[studioID]?.available, true)
        XCTAssertEqual(session.index.records[studioID]?.manual, true)
        XCTAssertTrue(session.isCustomApp(try XCTUnwrap(session.index.records[studioID])))
        XCTAssertTrue(session.state.active.appIDs.contains(studioID))
        XCTAssertTrue(session.state.active.appIDs.contains(tempID))
        XCTAssertTrue(session.index.search("CustomStudio", aliases: [:]).contains(studioID))
        XCTAssertGreaterThanOrEqual(session.state.active.pages.count, baselinePagesCount)
        if baselinePagesCount > 1 {
            XCTAssertEqual(session.state.active.pages.first, baselineFirstPage, "Existing first page order must stay intact")
        }
        XCTAssertTrue(session.flush())
        session.index.stop()

        // 3. Reload from persisted `state.json` -> custom apps survive reload
        let reloaded = Session(directory: sessionDir)
        XCTAssertEqual(reloaded.prefs.customApps.count, 2)
        reloaded.start()
        for _ in 0..<100 where !reloaded.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(reloaded.index.ready)
        XCTAssertEqual(reloaded.index.records[studioID]?.available, true)
        XCTAssertEqual(reloaded.index.records[tempID]?.available, true)
        XCTAssertTrue(reloaded.state.active.appIDs.contains(studioID))
        XCTAssertTrue(reloaded.state.active.appIDs.contains(tempID))

        // 4. Manual refresh preserves existing custom apps and triggers non-intrusive feedback
        let refreshDone1 = expectation(description: "refreshAppsKeep")
        reloaded.refreshApps { refreshDone1.fulfill() }
        await fulfillment(of: [refreshDone1], timeout: 5.0)
        XCTAssertTrue(reloaded.didJustRefreshApps)
        XCTAssertEqual(reloaded.index.records[studioID]?.available, true)
        XCTAssertTrue(reloaded.state.active.appIDs.contains(studioID))

        // 5. Simulate uninstalling `TempTool.app` on disk -> manual refresh validates path existence and prunes stale tile
        try fm.removeItem(at: tempToolURL)
        let refreshDone2 = expectation(description: "refreshAppsPruneUninstalled")
        reloaded.refreshApps { refreshDone2.fulfill() }
        await fulfillment(of: [refreshDone2], timeout: 5.0)
        XCTAssertEqual(reloaded.index.records[tempID]?.available, false)
        XCTAssertFalse(reloaded.state.active.appIDs.contains(tempID), "Uninstalled stale entry must be pruned from active canvas")
        XCTAssertTrue(reloaded.state.active.appIDs.contains(studioID), "Remaining custom app must stay untouched")

        // 6. Remove `CustomStudio.app` from custom list -> removed from OVIA, original `.app` on disk is NEVER deleted
        let removeDone = expectation(description: "removeCustomApp")
        reloaded.removeCustomApp(url: customStudioURL) { removeDone.fulfill() }
        await fulfillment(of: [removeDone], timeout: 5.0)
        XCTAssertFalse(reloaded.prefs.customApps.contains { $0.standardizedFileURL.path.lowercased() == customStudioURL.path.lowercased() })
        XCTAssertFalse(reloaded.state.active.appIDs.contains(studioID))
        XCTAssertEqual(reloaded.index.records[studioID]?.available, false)
        XCTAssertTrue(fm.fileExists(atPath: customStudioURL.path),
                      "Removing from OVIA custom list must NEVER delete the original .app bundle on disk")
        XCTAssertTrue(fm.fileExists(atPath: customStudioURL.appendingPathComponent("Contents/MacOS/CustomStudio").path))
    }

    @MainActor
    func testRefreshAppsReentrancyGuardAndReset() async throws {
        let fm = FileManager.default
        let sandbox = AppDiscovery.canonicalFileURL(TestPaths.unique("RefreshReentrancy"))
        defer { try? fm.removeItem(at: sandbox) }

        let session = Session(directory: sandbox.appendingPathComponent("SessionData", isDirectory: true))
        session.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        session.start()
        for _ in 0..<100 where !session.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(session.index.ready)
        defer { session.index.stop() }

        XCTAssertFalse(session.isRefreshingApps)

        let firstDone = expectation(description: "firstRefreshCompletes")
        var duplicateExecuted = false
        session.refreshApps(showHUD: true) {
            firstDone.fulfill()
        }
        XCTAssertTrue(session.isRefreshingApps, "isRefreshingApps must turn true synchronously when refresh starts")

        // Duplicate trigger while scanning must be ignored without re-entering or clearing active flag.
        session.refreshApps(showHUD: false) {
            duplicateExecuted = true
        }
        XCTAssertTrue(session.isRefreshingApps)
        XCTAssertFalse(duplicateExecuted)

        await fulfillment(of: [firstDone], timeout: 5.0)
        XCTAssertFalse(session.isRefreshingApps, "isRefreshingApps must reliably reset to false on completion")
        XCTAssertTrue(session.didJustRefreshApps)
        XCTAssertTrue(session.showRefreshHUD)
        XCTAssertFalse(duplicateExecuted, "Re-entrant refresh call while scanning must be ignored")

        // Subsequent trigger after completion must run cleanly and reset HUD flag when showHUD is false.
        let secondDone = expectation(description: "secondRefreshCompletes")
        session.refreshApps(showHUD: false) {
            secondDone.fulfill()
        }
        XCTAssertTrue(session.isRefreshingApps)
        await fulfillment(of: [secondDone], timeout: 5.0)
        XCTAssertFalse(session.isRefreshingApps)
        XCTAssertTrue(session.didJustRefreshApps)
        XCTAssertFalse(session.showRefreshHUD)
    }

    @MainActor
    func testConsecutiveRefreshCancelsPreviousHighlightTaskAndSyncsRoots() async throws {
        let fm = FileManager.default
        let sandbox = AppDiscovery.canonicalFileURL(TestPaths.unique("RefreshHighlightRace"))
        defer { try? fm.removeItem(at: sandbox) }

        let extraRoot = sandbox.appendingPathComponent("ExtraApps", isDirectory: true)
        try fm.createDirectory(at: extraRoot, withIntermediateDirectories: true)
        let extraAppURL = extraRoot.appendingPathComponent("ExtraRootApp.app", isDirectory: true)
        try writeMockMacApp(at: extraAppURL, bundleID: "com.mock.extraroot", executable: "ExtraRootApp")

        let session = Session(directory: sandbox.appendingPathComponent("SessionData", isDirectory: true))
        session.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        session.start()
        for _ in 0..<100 where !session.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(session.index.ready)
        defer { session.index.stop() }

        // 1. First refresh completes and starts its 2-second highlight timer.
        let firstDone = expectation(description: "firstRefreshHighlight")
        session.refreshApps(showHUD: true) { firstDone.fulfill() }
        await fulfillment(of: [firstDone], timeout: 5.0)
        XCTAssertTrue(session.didJustRefreshApps)
        XCTAssertTrue(session.showRefreshHUD)

        // Wait 1.15s (still within refresh #1's 2.0s window), then add a new root and run refresh #2.
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertTrue(session.didJustRefreshApps)

        session.state.preferences.roots.append(extraRoot)
        let secondDone = expectation(description: "secondRefreshHighlight")
        session.refreshApps(showHUD: true) { secondDone.fulfill() }
        await fulfillment(of: [secondDone], timeout: 5.0)
        XCTAssertTrue(session.didJustRefreshApps)
        XCTAssertTrue(session.showRefreshHUD)
        XCTAssertTrue(session.index.records.values.contains { $0.bundleID == "com.mock.extraroot" && $0.available },
                      "refreshApps must sync updated prefs.roots into ApplicationIndex")

        // Wait 1.10s: now > 2.25s since refresh #1 finished (past #1's original expiry),
        // yet well inside refresh #2's fresh 2.0s highlight window.
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertTrue(session.didJustRefreshApps,
                      "Cancelled 2s highlight task from refresh #1 must not prematurely reset refresh #2")
        XCTAssertTrue(session.showRefreshHUD)

        // Wait another 1.15s (> 2.25s since refresh #2 finished) -> highlight and HUD cleanly expire.
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertFalse(session.didJustRefreshApps)
        XCTAssertFalse(session.showRefreshHUD)
    }
}
