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

    func testOrganizePreservesAllFinishedPagesAndFinishStripsBlankPagesWithoutForcingTailApps() {
        var state = Workspace()
        let allApps = (0..<170).map { _ in UUID() }

        // Start from scratch, curate 24 on Page 0, leave Page 1 blank, place 12 on Page 2, and leave trailing blank Page 3
        state.begin(quick: false, empty: true)
        state.editing.move(Array(allApps[0..<24]), to: .end(0), preserveEmptyPages: true)
        state.editing.appendPage()
        state.editing.move(Array(allApps[24..<36]), to: .end(2), preserveEmptyPages: true)
        state.editing.appendPage()
        XCTAssertEqual(state.editing.pages.map(\.count), [24, 0, 12, 0])

        // Finish Organize: strips ALL blank pages (Page 1 & Page 3) and does NOT force-append unorganized apps!
        state.finish()
        XCTAssertEqual(state.active.pages.map(\.count), [24, 12])
        XCTAssertEqual(state.active.pageOrigins, [.manual, .manual])
        XCTAssertEqual(state.active.appIDs.count, 36)
        XCTAssertTrue(state.valid())

        // Re-entering Organize Current Layout (`empty: false`) preserves 100% of finished pages in-place!
        state.begin(quick: false, empty: false)
        XCTAssertEqual(state.editing.pages.map(\.count), [24, 12])
        XCTAssertEqual(state.editing.appIDs.count, 36)
        state.finish()
        XCTAssertEqual(state.active.pages.map(\.count), [24, 12])
    }

    func testEmptyManualDraftSavesCleanSingleBlankPageAndQuickNeverAutoFills() {
        var state = Workspace()
        let allApps = (0..<50).map { _ in UUID() }

        // User curates zero apps and hits Done -> clean single empty page `[[]]`, zero forced tail pages.
        state.begin(quick: false, empty: true)
        state.finish()
        XCTAssertEqual(state.active.pages, [[]])
        XCTAssertEqual(state.active.pageOrigins, [.manual])
        XCTAssertTrue(state.valid())

        // Quick panel NEVER auto-fills remaining apps.
        state.begin(quick: true, empty: true)
        state.editing.move([allApps[0], allApps[1]], to: .end(0))
        state.finish()
        XCTAssertEqual(state.panel.appIDs, [allApps[0], allApps[1]])
    }

    func testManualFolderCountsAsOneSlotAndUnplacedAppsRemainInUnorganizedPool() {
        var state = Workspace()
        let apps = (0..<30).map { _ in UUID() }
        state.begin(quick: false, empty: true)
        state.editing.move([apps[0], apps[1], apps[2]], to: .end(0))
        state.editing.move([apps[1], apps[2]], to: .group(apps[0], "Tools"))
        state.finish()
        XCTAssertEqual(state.active.pages.count, 1)
        XCTAssertEqual(state.active.pages[0].count, 1) // 1 folder slot on curated page
        XCTAssertEqual(state.active.pages[0][0].children.count, 3)
        XCTAssertEqual(state.active.appIDs, [apps[0], apps[1], apps[2]])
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
    func testDockMenuContainsOrganizeRefreshAndSettings() throws {
        let root = TestPaths.unique("MenuTest")
        let host = Controller()
        let session = Session(directory: root)
        host.s = session
        session.host = host
        let menu = host.dockMenu()
        XCTAssertEqual(menu.items.count, 3)
        XCTAssertEqual(menu.items[0].representedObject as? String, "organize")
        XCTAssertEqual(menu.items[1].representedObject as? String, "refreshApps")
        XCTAssertEqual(menu.items[2].representedObject as? String, "settings")
        for item in menu.items {
            XCTAssertFalse(item.title.hasSuffix("…") || item.title.hasSuffix("..."))
            let image = try XCTUnwrap(item.image)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, 15)
            XCTAssertEqual(image.size.height, 15)
        }
        let statusMenu = host.statusMenu()
        let actionItems = statusMenu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(actionItems.count, 5)
        XCTAssertEqual(actionItems.compactMap { $0.representedObject as? String },
                       ["toggleActive", "organize", "refreshApps", "settings", "quit"])
        for item in actionItems {
            XCTAssertFalse(item.title.hasSuffix("…") || item.title.hasSuffix("..."))
            let image = try XCTUnwrap(item.image)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size.width, 15)
            XCTAssertEqual(image.size.height, 15)
            XCTAssertFalse(image.representations.isEmpty)
        }
        try? FileManager.default.removeItem(at: root)
    }

    func testMenuTemplateIconsRenderConcretePixels() throws {
        for (glyph, size) in [(OVIAIcon.Glyph.brandMark, CGFloat(17)), (.brandMark, 15), (.organize, 15), (.refresh, 15), (.settings, 15), (.quit, 15)] {
            let img = OVIAIcon.templateImage(glyph, size: size)
            XCTAssertTrue(img.isTemplate)
            XCTAssertEqual(img.representations.count, 2, "Expected @2x and @3x concrete bitmap reps")
            let bitmap = try XCTUnwrap(img.representations.compactMap { $0 as? NSBitmapImageRep }.first)
            var opaquePixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if let c = bitmap.colorAt(x: x, y: y), c.alphaComponent > 0.2 {
                        opaquePixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(opaquePixels, 20, "Icon \(glyph) rendered empty bitmap")
        }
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
