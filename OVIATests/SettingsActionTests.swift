import AppKit
import SwiftUI
import XCTest
@testable import OVIA

final class SettingsActionTests: XCTestCase {
    @MainActor func testResponsiveActionGridAndHeaderChromeInBothLanguages() {
        defer { setLanguage(0) }
        for language in [1, 2] {
            setLanguage(language)
            let topItems: [SettingsActionItem] = [
                .init(tr("Organize Current Layout"), icon: .organize) {},
                .init(tr("Start from Scratch"), icon: .add) {},
                .init(tr("Edit Expanded Apps"), icon: .panel) {}
            ]
            let grid = NSHostingView(rootView: SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: topItems))
            grid.frame = NSRect(x: 0, y: 0, width: 720 - 205 - 56, height: 120)
            grid.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(grid.fittingSize.height, 120)

            let compact = NSHostingView(rootView: SettingsAction(tr("Open"), fullWidth: false) {})
            let full = NSHostingView(rootView: SettingsAction(tr("Organize Current Layout"), icon: .organize, fullWidth: true) {})
            XCTAssertGreaterThan(compact.fittingSize.width, 0)
            XCTAssertGreaterThan(full.fittingSize.width, 0)
        }

        // Rubber-band math invariants
        XCTAssertEqual(ElasticOverScrollMath.rubberBand(0), 0)
        let small = ElasticOverScrollMath.rubberBand(20, maxOffset: 18)
        let medium = ElasticOverScrollMath.rubberBand(60, maxOffset: 18)
        let large = ElasticOverScrollMath.rubberBand(400, maxOffset: 18)
        XCTAssertGreaterThan(small, 0)
        XCTAssertGreaterThan(medium, small)
        XCTAssertGreaterThan(large, medium)
        XCTAssertLessThan(large, 18)
        XCTAssertEqual(ElasticOverScrollMath.rubberBand(-60, maxOffset: 18), -medium, accuracy: 0.0001)
    }

    @MainActor func testMainWindowHasNoTopRightOrganizeOrSettingsButtons() {
        let dir = TestPaths.unique("HeaderChromeTest")
        let host = Controller()
        let session = Session(directory: dir)
        host.s = session
        session.host = host
        session.mode = .window
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: dir)
        }
        let hosting = NSHostingView(rootView: LauncherView(s: session, index: session.index))
        hosting.frame = window.contentView!.bounds
        window.contentView = hosting
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        func labels(in view: NSView) -> [String] {
            var out = [String]()
            if let label = view.accessibilityLabel(), !label.isEmpty { out.append(label) }
            for sub in view.subviews { out.append(contentsOf: labels(in: sub)) }
            return out
        }
        let all = Set(labels(in: hosting))
        XCTAssertFalse(all.contains(tr("Settings")))
        XCTAssertFalse(all.contains(tr("Save as Preset")))
    }

    @MainActor func testSettingsScrollViewsBounceAndHideScrollers() {
        let dir = TestPaths.unique("SettingsBounceTest")
        let host = Controller()
        let session = Session(directory: dir)
        host.s = session
        session.host = host
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: dir)
        }
        let hosting = NSHostingView(rootView: SettingsView(s: session, host: host, about: false))
        hosting.frame = window.contentView!.bounds
        window.contentView = hosting
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))

        func scrollViews(in view: NSView) -> [NSScrollView] {
            var found = [NSScrollView]()
            if let sv = view as? NSScrollView { found.append(sv) }
            for sub in view.subviews { found.append(contentsOf: scrollViews(in: sub)) }
            return found
        }
        func sidebar(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView, table.numberOfRows == 6 { return table }
            return view.subviews.lazy.compactMap(sidebar(in:)).first
        }

        let list = sidebar(in: hosting)
        for row in [0, 1, 2, 3, 4, 5] {
            list?.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
            window.layoutIfNeeded()
            let scrollers = scrollViews(in: hosting)
            XCTAssertFalse(scrollers.isEmpty, "Expected NSScrollView on row \(row)")
            for sv in scrollers {
                XCTAssertEqual(sv.verticalScrollElasticity, .allowed, "row \(row) elasticity=\(sv.verticalScrollElasticity.rawValue)")
                XCTAssertFalse(sv.hasVerticalScroller, "row \(row) vertical scroller enabled")
                XCTAssertFalse(sv.hasHorizontalScroller, "row \(row) horizontal scroller enabled")
            }
        }

        // Also verify LibraryView (Unorganized panel) hides all scrollbars and bounces vertically.
        let libWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
        libWindow.isReleasedWhenClosed = false
        defer {
            libWindow.contentView = nil
            libWindow.close()
        }
        let libHost = NSHostingView(rootView: LibraryWindow(s: session))
        libHost.frame = libWindow.contentView!.bounds
        libWindow.contentView = libHost
        libWindow.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let libScrollers = scrollViews(in: libHost)
        XCTAssertFalse(libScrollers.isEmpty, "Expected NSScrollView in LibraryView")
        for sv in libScrollers {
            XCTAssertEqual(sv.verticalScrollElasticity, .allowed)
            XCTAssertFalse(sv.hasVerticalScroller)
            XCTAssertFalse(sv.hasHorizontalScroller)
        }

        // Also verify Expanded Mode (Quick Panel) hides all scrollbars and bounces vertically.
        session.mode = .quick
        session.state.panel = Layout(pages: [(0..<12).map { _ in Tile(id: UUID()) }])
        let quickWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 280),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        quickWindow.isReleasedWhenClosed = false
        defer {
            quickWindow.contentView = nil
            quickWindow.close()
        }
        let quickHost = NSHostingView(rootView: LauncherView(s: session, index: session.index))
        quickHost.frame = quickWindow.contentView!.bounds
        quickWindow.contentView = quickHost
        quickWindow.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let quickScrollers = scrollViews(in: quickHost)
        XCTAssertFalse(quickScrollers.isEmpty, "Expected NSScrollView in Expanded Mode")
        for sv in quickScrollers {
            XCTAssertEqual(sv.verticalScrollElasticity, .allowed)
            XCTAssertFalse(sv.hasVerticalScroller)
            XCTAssertFalse(sv.hasHorizontalScroller)
        }
    }

    @MainActor func testRefreshingAppsDisablesSettingsRefreshButtonsAndMenuValidation() throws {
        let dir = TestPaths.unique("RefreshingDisableSync")
        let host = Controller()
        let session = Session(directory: dir)
        host.s = session
        session.host = host
        let previousMainMenu = NSApp.mainMenu
        defer {
            NSApp.mainMenu = previousMainMenu
            session.index.stop()
            try? FileManager.default.removeItem(at: dir)
        }

        // 1. Validate AppKit menu items across Dock, Status Bar, and Main Menu (`⌘R`).
        host.menus()
        let dock = host.dockMenu()
        let status = host.statusMenu()
        let appSubmenu = try XCTUnwrap(NSApp.mainMenu?.items.first?.submenu)

        let refreshItems = [dock, status, appSubmenu].compactMap { menu in
            menu.items.first { ($0.representedObject as? String) == "refreshApps" }
        }
        XCTAssertEqual(refreshItems.count, 3, "Expected refreshApps item in Dock, Status, and App menus")
        let organizeItem = try XCTUnwrap(dock.items.first { ($0.representedObject as? String) == "organize" })

        session.isRefreshingApps = false
        for item in refreshItems {
            XCTAssertTrue(host.validateMenuItem(item), "refreshApps menu item should be enabled when idle")
        }
        XCTAssertTrue(host.validateMenuItem(organizeItem))

        session.isRefreshingApps = true
        for item in refreshItems {
            XCTAssertFalse(host.validateMenuItem(item), "refreshApps menu item must disable while scanning")
        }
        XCTAssertTrue(host.validateMenuItem(organizeItem), "Non-refresh menu items must remain enabled")

        // 2. Verify BOTH SettingsView refresh entries (Organize & Presets custom apps grid and
        //    Data & Backups app folders grid) stay strictly synchronized with `session.isRefreshingApps`
        //    and `session.didJustRefreshApps`, and render cleanly in SettingsActionGrid.
        let refreshTitle = tr("Refresh Apps")
        let refreshedTitle = tr("App list refreshed")
        for isRefreshing in [false, true, false] {
            session.isRefreshingApps = isRefreshing
            session.didJustRefreshApps = false

            let customItems = SettingsView.customAppsActionItems(s: session, host: host)
            let customRefresh = try XCTUnwrap(customItems.first { $0.title == refreshTitle })
            XCTAssertEqual(customRefresh.disabled, isRefreshing,
                           "Organize & Presets Refresh Apps disabled state must match isRefreshingApps=\(isRefreshing)")
            XCTAssertFalse(customItems[0].disabled, "Add Applications must remain enabled while refreshing")

            let folderItems = SettingsView.appFoldersActionItems(s: session, host: host, cacheCleared: false) {}
            let folderRefresh = try XCTUnwrap(folderItems.first { $0.title == refreshTitle })
            XCTAssertEqual(folderRefresh.disabled, isRefreshing,
                           "Data & Backups Refresh Apps disabled state must match isRefreshingApps=\(isRefreshing)")
            XCTAssertFalse(folderItems[0].disabled, "Add folder must remain enabled while refreshing")
            XCTAssertFalse(folderItems[2].disabled, "Clear icon cache must remain enabled while refreshing")

            for (cols, items, label) in [
                (2, customItems, "Organize & Presets"),
                (3, folderItems, "Data & Backups")
            ] {
                let grid = NSHostingView(rootView: SettingsActionGrid(preferredColumns: cols, fallbackColumns: 2, items: items))
                grid.frame = NSRect(x: 0, y: 0, width: 520, height: 120)
                grid.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(grid.fittingSize.width, 0, "Expected non-empty grid in \(label)")
                XCTAssertLessThanOrEqual(grid.fittingSize.height, 120, "Grid height overflow in \(label)")
            }
        }

        // Verify post-refresh feedback state keeps both buttons enabled with refreshed title.
        session.isRefreshingApps = false
        session.didJustRefreshApps = true
        let customAfter = try XCTUnwrap(SettingsView.customAppsActionItems(s: session, host: host).first { $0.title == refreshedTitle })
        let folderAfter = try XCTUnwrap(SettingsView.appFoldersActionItems(s: session, host: host, cacheCleared: false) {}.first { $0.title == refreshedTitle })
        XCTAssertFalse(customAfter.disabled)
        XCTAssertFalse(folderAfter.disabled)
    }
}
