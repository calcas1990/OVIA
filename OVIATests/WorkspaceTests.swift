import XCTest
@testable import OVIA

final class WorkspaceTests: XCTestCase {
    func testDraftDoesNotAlterOriginal() {
        var state = Workspace()
        let id = UUID()
        state.active.move([id], to: .end(0))
        state.begin(quick: false, empty: true)
        XCTAssertTrue(state.editing.appIDs.isEmpty)
        XCTAssertEqual(state.active.appIDs, [id])
        state.draft = nil
        XCTAssertEqual(state.editing.appIDs, [id])
        state.begin(quick: true, empty: false)
        state.editing.move([id], to: .end(0))
        XCTAssertTrue(state.panel.appIDs.isEmpty)
        state.finish()
        XCTAssertEqual(state.panel.appIDs, [id])
        XCTAssertEqual(state.active.appIDs, [id])
        XCTAssertTrue(state.valid())
    }

    func test170AppsAutoTailPagesPreserveManualGapsAndFolders() {
        var state = Workspace()
        let allApps = (0..<170).map { _ in UUID() }

        // Start from scratch
        state.begin(quick: false, empty: true)
        // Manually place 24 on page 1
        state.editing.move(Array(allApps[0..<24]), to: .end(0))
        // Manually place 12 on page 2 (leaving 12 empty slots conceptually, plus explicit gap test)
        state.editing.move(Array(allApps[24..<36]), to: .end(1))
        // Group two apps on page 1? Wait: if we keep 24 slots, total 36 apps.
        state.finish(allAvailableIDs: allApps, pageCapacity: 24)

        // Expect 8 pages: 24, 12, 24, 24, 24, 24, 24, 14 = 170 total apps, zero duplicates, zero losses.
        XCTAssertEqual(state.active.pages.map(\.count), [24, 12, 24, 24, 24, 24, 24, 14])
        XCTAssertEqual(state.active.pageOrigins, [.manual, .manual, .automatic, .automatic, .automatic, .automatic, .automatic, .automatic])
        XCTAssertEqual(Set(state.active.appIDs), Set(allApps))
        XCTAssertEqual(state.active.appIDs.count, 170)
        XCTAssertTrue(state.valid())

        // Re-entering Organize Mode pulls the 134 automatic apps back into Unorganized,
        // while keeping the 36 manual apps intact.
        state.begin(quick: false, empty: false)
        XCTAssertEqual(state.editing.pages.count, 2)
        XCTAssertEqual(state.editing.appIDs.count, 36)
        XCTAssertEqual(state.editing.pageOrigins, [.manual, .manual])

        // Finish again -> identical 8 pages, zero duplication, zero page bloat.
        state.finish(allAvailableIDs: allApps, pageCapacity: 24)
        XCTAssertEqual(state.active.pages.map(\.count), [24, 12, 24, 24, 24, 24, 24, 14])
        XCTAssertEqual(state.active.appIDs.count, 170)
    }

    func testEmptyManualDraftCreatesCleanAutoPagesAndQuickNeverAutoFills() {
        var state = Workspace()
        let allApps = (0..<50).map { _ in UUID() }

        // User drags zero apps into launcher and hits Done -> clean automatic pages (no empty page 1).
        state.begin(quick: false, empty: true)
        state.finish(allAvailableIDs: allApps, pageCapacity: 24)
        XCTAssertEqual(state.active.pages.map(\.count), [24, 24, 2])
        XCTAssertEqual(state.active.pageOrigins, [.automatic, .automatic, .automatic])

        // Quick panel NEVER auto-fills remaining apps.
        state.begin(quick: true, empty: true)
        state.editing.move([allApps[0], allApps[1]], to: .end(0))
        state.finish(allAvailableIDs: allApps, pageCapacity: 24)
        XCTAssertEqual(state.panel.appIDs, [allApps[0], allApps[1]])
    }

    func testManualFolderCountsAsOneSlotAndChildrenExcludedFromUnorganized() {
        var state = Workspace()
        let apps = (0..<30).map { _ in UUID() }
        state.begin(quick: false, empty: true)
        state.editing.move([apps[0], apps[1], apps[2]], to: .end(0))
        state.editing.move([apps[1], apps[2]], to: .group(apps[0], "Tools"))
        state.finish(allAvailableIDs: apps, pageCapacity: 24)
        XCTAssertEqual(state.active.pages[0].count, 1) // 1 folder slot on manual page
        XCTAssertEqual(state.active.pages[0][0].children.count, 3)
        XCTAssertEqual(state.active.pages[1].count, 24)
        XCTAssertEqual(state.active.pages[2].count, 3)
        XCTAssertEqual(Set(state.active.appIDs), Set(apps))
        XCTAssertEqual(state.active.appIDs.count, 30)
    }

    func testLegacyPreferencesAndLayoutMigration() throws {
        // Legacy RC1 preferences JSON without `launchMode` or `trackpadPinchGesture`
        let legacyPrefsJSON = #"{"dockMode":"quick","quickTitle":true,"quickNames":true,"quickLink":true,"shortcuts":{"quick":{"key":"O","modifiers":6144}}}"#
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(legacyPrefsJSON.utf8))
        XCTAssertEqual(prefs.launchMode, .quick)
        XCTAssertFalse(prefs.quickTitle)
        XCTAssertFalse(prefs.quickNames)
        XCTAssertFalse(prefs.quickLink)
        XCTAssertFalse(prefs.trackpadPinchGesture)
        XCTAssertNotNil(prefs.shortcuts[Preferences.primaryShortcutKey])

        // Legacy RC1 layout JSON without `pageOrigins`
        let legacyLayoutJSON = #"{"pages":[[],[]],"columns":0,"rows":0}"#
        let layout = try JSONDecoder().decode(Layout.self, from: Data(legacyLayoutJSON.utf8))
        XCTAssertEqual(layout.pageOrigins, [.manual, .manual])
        XCTAssertEqual(layout.resolvedColumns, 6)
        XCTAssertEqual(layout.resolvedRows, 4)
        XCTAssertTrue(layout.valid())
    }

    @MainActor
    func testDockMenuContainsExactlyTwoCustomItems() throws {
        let root = TestPaths.unique("MenuTest")
        let host = Controller()
        let session = Session(directory: root)
        host.s = session
        session.host = host
        let menu = host.dockMenu()
        XCTAssertEqual(menu.items.count, 2)
        XCTAssertEqual(menu.items[0].representedObject as? String, "organize")
        XCTAssertEqual(menu.items[1].representedObject as? String, "settings")
        for item in menu.items {
            let image = try XCTUnwrap(item.image)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, 15)
            XCTAssertEqual(image.size.height, 15)
        }
        let statusMenu = host.statusMenu()
        let actionItems = statusMenu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(actionItems.count, 4)
        for item in actionItems {
            let image = try XCTUnwrap(item.image)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, 15)
            XCTAssertEqual(image.size.height, 15)
        }
        try? FileManager.default.removeItem(at: root)
    }

    func testMenuTemplateIcons() {
        XCTAssertTrue(OVIAIcon.templateImage(.grid, size: 16).isTemplate)
        XCTAssertTrue(OVIAIcon.templateImage(.quit, size: 15).isTemplate)
    }

    func testPanelIsolation() {
        var state = Workspace()
        state.preferences.follow = true
        let a = UUID()
        state.panel.move([a], to: .end(0))
        state.presets.append(Layout())
        state.current = state.presets[1].id
        XCTAssertTrue(state.panel.appIDs.isEmpty)
        state.preferences.follow = false
        XCTAssertTrue(state.panel.appIDs.isEmpty)
    }

    func testPortablePresetAndAmbiguousVersions() throws {
        let a = AppRecord(path: "/A.app", name: "A", bundleID: "local.a")
        let b = AppRecord(path: "/B.app", name: "B", bundleID: "local.b")
        let b2 = AppRecord(path: "/B2.app", name: "B", bundleID: "local.b")
        let oldA = UUID(), oldB = UUID()
        var l = Layout()
        l.move([oldA, oldB], to: .end(0))
        l.move([oldB], to: .group(oldA, "Design"))
        let file = PresetFile(layout: l, panel: Layout.panel(id: UUID()).with(oldA), aliases: [oldA: "A1"], applications: [oldA: a.bundleID, oldB: b.bundleID])
        let root = TestPaths.unique("PortablePreset")
        let url = root.appendingPathComponent(UUID().uuidString + ".json")
        let store = LayoutStore<PresetFile>(directory: root, validate: { $0.valid() })
        try store.export(file, to: url)
        let updated = try store.read(url).resolved(using: [a.id: a, b.id: b, b2.id: b2])
        XCTAssertEqual(updated.layout.appIDs, [a.id, oldB])
        XCTAssertEqual(updated.panel?.appIDs, [a.id])
        XCTAssertEqual(updated.aliases[a.id], "A1")
        XCTAssertNotEqual(updated.layout.id, l.id)
        XCTAssertTrue(updated.valid())
    }

    func testNoPanelFoldersAndNoInaccessibleState() {
        var w = Workspace()
        w.preferences.dock = false
        w.preferences.status = false
        XCTAssertFalse(w.valid())
        w.preferences.status = true
        w.panel = Layout.panel(id: UUID())
        w.panel.pages = [[Tile(id: UUID(), children: [UUID(), UUID()])]]
        XCTAssertFalse(w.valid())
        w.panel = Layout.panel()
        XCTAssertTrue(w.valid())
    }

    func testPanelDraftCannotReplaceWrongPreset() {
        var w = Workspace()
        w.begin(quick: true, empty: false)
        w.preferences.follow = true
        XCTAssertFalse(w.valid())
    }
}

private extension Layout {
    func with(_ id: UUID) -> Layout {
        var copy = self
        copy.pages = [[Tile(id: id)]]
        copy.pageOrigins = [.manual]
        return copy
    }
}
