import XCTest
import SwiftUI
import ScreenCaptureKit
@testable import OVIA

final class RuntimeTests: XCTestCase {
    @MainActor func testWorkspaceLifecycle() async throws {
        continueAfterFailure = false
        let root = TestPaths.root
        let folder = TestPaths.unique("RuntimeBuild6")
        let evidence = root.appendingPathComponent("03_Reports/Runtime/Build6")
        let interaction = root.appendingPathComponent("03_Reports/Interaction")
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: interaction, withIntermediateDirectories: true)

        let host = Controller()
        let s = Session(directory: folder)
        host.s = s
        s.host = host
        s.start()
        setLanguage(1)
        s.state.preferences.language = 1
        s.state.preferences.quickOutside = false
        XCTAssertEqual(tr("Search"), "搜索")
        XCTAssertEqual(tr("Full Screen"), "全屏模式")
        XCTAssertEqual(tr("Window"), "窗口模式")
        XCTAssertEqual(tr("Quick Panel"), "展开模式")
        XCTAssertEqual(tr("Unorganized"), "待整理")

        defer {
            host.closeSurfaces()
            host.settings?.close()
            setLanguage(0)
        }

        func pause(_ ms: Int = 380) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        func capture(_ window: NSWindow?, _ name: String, to dir: URL? = nil) async throws {
            let w = try XCTUnwrap(window, name)
            let content = try await SCShareableContent.currentProcess
            guard let own = content.windows.first(where: {
                $0.windowID == w.windowNumber && $0.owningApplication?.processID == getpid()
            }) else { throw XCTSkip("No process-local window") }
            let filter = SCContentFilter(desktopIndependentWindow: own)
            let config = SCStreamConfiguration()
            config.width = max(1, Int(w.frame.width))
            config.height = max(1, Int(w.frame.height))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let outDir = dir ?? evidence
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: outDir.appendingPathComponent(name + ".png"))
        }

        for _ in 0..<100 where !s.index.ready { try await pause(100) }
        XCTAssertTrue(s.index.ready)
        let initial = s.state.active
        XCTAssertGreaterThan(initial.appIDs.count, 5)
        XCTAssertTrue(s.state.panel.appIDs.isEmpty)

        // 1. Window mode default size (960x680) + continuous rounded glass
        host.show(.window)
        try await pause(840)
        XCTAssertTrue(host.main is GlassWindow)
        XCTAssertTrue(host.main?.styleMask.contains(.resizable) == true)
        func checkSearch(_ minimum: CGFloat, full: Bool = false) throws {
            let field = try XCTUnwrap(host.searchField)
            let box = field.convert(field.bounds, to: nil)
            let windowWidth = try XCTUnwrap(host.main).frame.width
            XCTAssertGreaterThanOrEqual(box.width, minimum)
            XCTAssertGreaterThan(box.minX, 96)
            XCTAssertLessThan(box.maxX, windowWidth - 112)
            XCTAssertEqual(field.font?.pointSize, full ? 17 : 15)
            if let rootView = host.main?.contentView as? GlassWindowShellView {
                let lights = try XCTUnwrap(rootView.subviews.compactMap { $0 as? TrafficLightsView }.first)
                XCTAssertEqual(rootView.bounds.maxY - lights.frame.midY, 30)
                XCTAssertEqual(lights.frame.minX, 23)
                XCTAssertEqual(lights.subviews.count, 3)
                for button in lights.subviews {
                    let center = CGPoint(x: button.frame.midX, y: button.frame.midY)
                    XCTAssertTrue(rootView.hitTest(lights.convert(center, to: rootView.superview)) === button)
                }
            }
        }
        try checkSearch(370)
        try await capture(host.main, "Window-Default")

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            host.main?.appearance = NSAppearance(named: appearance)
            try await pause()
            try await capture(host.main, appearance == .aqua ? "Window-Light" : "Window-Dark")
        }
        host.main?.appearance = nil
        s.page = 1
        try await pause()
        try await capture(host.main, "System-Continuation")
        for tile in initial.pages[0] where tile.isFolder {
            s.folder = tile.id
            try await pause()
            try await capture(host.main, tile.name == tr("Other") ? "Other" : "Games")
            s.folder = nil
            try await pause()
        }
        s.page = 2
        try await pause()
        try await capture(host.main, "Third-Party")
        s.page = 0
        try await pause()

        // 2. Minimum size check (no clipping, still 6x4)
        let minSize = host.currentMinWindowSize()
        host.main?.setFrame(CGRect(origin: host.main!.frame.origin, size: minSize), display: true)
        try await pause(450)
        XCTAssertEqual(s.capacity, 24)
        try checkSearch(170)
        try await capture(host.main, "Window-Min")

        // 3. Expanded size check (still fixed 6x4 = 24 slots!)
        host.main?.setFrame(CGRect(origin: host.main!.frame.origin, size: CGSize(width: 1280, height: 860)), display: true)
        try await pause(450)
        XCTAssertEqual(s.capacity, 24)
        try await capture(host.main, "Window-Large")

        // Restore default size for drag/folder interaction tests
        host.main?.setFrame(CGRect(origin: host.main!.frame.origin, size: CGSize(width: 960, height: 680)), display: true)
        try await pause(450)

        let ids = Array(initial.appIDs.prefix(6))
        func findInput(_ v: NSView) -> GridInput.InputView? {
            if let input = v as? GridInput.InputView { return input }
            return v.subviews.compactMap(findInput).first
        }
        let input = try XCTUnwrap(findInput(XCTUnwrap(host.main?.contentView)))
        func mouse(_ kind: NSEvent.EventType, _ index: Int, _ dx: CGFloat = 0, _ dy: CGFloat = 0) throws {
            var point = input.config.metrics.iconCenter(index)
            point.x += dx
            point.y += dy
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: input.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.main!.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5))
            switch kind {
            case .leftMouseDown: input.mouseDown(with: event)
            case .leftMouseDragged: input.mouseDragged(with: event)
            default: input.mouseUp(with: event)
            }
        }

        // 4. Drag reorder test + capture mid-drag frame (verify zero gray box / blue outline / ghost)
        try mouse(.leftMouseDown, 3)
        try mouse(.leftMouseDragged, 2, -20, -10)
        try await pause(280)
        try await capture(host.main, "Dragging-Clean", to: interaction)
        try mouse(.leftMouseDragged, 1, -30)
        try mouse(.leftMouseUp, 1, -30)
        XCTAssertEqual(s.layout.appIDs.prefix(4).map { $0 }, [ids[0], ids[3], ids[1], ids[2]])
        s.undo(redo: false)
        try await pause()

        // 5. Real drag-to-group -> dwell -> auto-create -> auto-expand folder
        try mouse(.leftMouseDown, 1)
        try mouse(.leftMouseDragged, 0)
        try await pause(460)
        XCTAssertEqual(s.layout, initial)
        try mouse(.leftMouseUp, 0)
        try await pause(420)
        XCTAssertEqual(s.layout.pages[0][0].children, [ids[0], ids[1]])
        XCTAssertNotNil(s.folder)
        try await capture(host.main, "Folder-Created", to: interaction)
        try await capture(host.main, "Folder")

        // 6. Auto-dissolve when removing down to 1 child
        s.move([ids[1]], to: .end(0))
        XCTAssertNil(s.folder)
        XCTAssertTrue(s.layout.pages[0][0].id == ids[0])
        s.undo(redo: false)
        XCTAssertEqual(s.layout.pages[0][0].children.count, 2)
        s.undo(redo: true)
        let expected = s.layout

        // 7. Dual-window Organize Mode (mutually exclusive left + Unorganized right)
        host.organize(quick: false, empty: true)
        try await pause(550)
        XCTAssertNotNil(host.library)
        XCTAssertTrue(host.library !== host.main)
        XCTAssertTrue(s.layout.appIDs.isEmpty)
        s.add(ids)
        try await pause(650)
        try await capture(host.main, "Edit-Left")
        try await capture(host.library, "Unorganized-Right")
        let populated = s.layout
        s.libraryQuery = "Safari"
        s.returnAllToLibrary()
        XCTAssertTrue(s.layout.appIDs.isEmpty)
        XCTAssertEqual(s.layout.pages, [[]])
        XCTAssertTrue(s.libraryQuery.isEmpty)
        XCTAssertEqual(s.state.active, expected)
        try await pause()
        try await capture(host.library, "Unorganized-All")
        s.undo(redo: false)
        XCTAssertEqual(s.layout, populated)
        XCTAssertTrue(s.flush())
        let recovered = Session(directory: folder)
        XCTAssertTrue(recovered.editing)
        XCTAssertEqual(recovered.layout.appIDs, ids)
        XCTAssertEqual(recovered.state.active, expected)
        host.endEdit(save: false)
        XCTAssertEqual(s.state.active, expected)

        // 7b. Save-as-preset from Organize Mode preserves the original preset
        let originalPresetID = s.state.current
        let originalPresetCount = s.state.presets.count
        host.organize(quick: false, empty: true)
        s.add(Array(ids.prefix(4)))
        host.endEdit(save: true, asNew: "Saved Draft")
        XCTAssertEqual(s.state.presets.count, originalPresetCount + 1)
        XCTAssertNotEqual(s.state.current, originalPresetID)
        XCTAssertEqual(s.state.active.name, "Saved Draft")
        XCTAssertEqual(s.state.presets.first(where: { $0.id == originalPresetID }), expected)
        s.state.presets.removeAll { $0.id != originalPresetID }
        s.state.current = originalPresetID
        s.state.primary = originalPresetID
        s.resetNavigation()
        XCTAssertEqual(s.state.active, expected)

        // 8. Expanded Mode (Quick Panel) — live bottom bubble during organize + clean icon-only bubble after save!
        host.organize(quick: true)
        XCTAssertEqual(s.mode, .quick)
        XCTAssertTrue(host.main is LauncherPanel)
        XCTAssertNotNil(host.library)
        s.add(Array(ids.prefix(3)))
        host.endEdit(save: true)
        try await pause(550)
        XCTAssertEqual(s.state.panel.appIDs.count, 3)
        XCTAssertFalse(s.editing)
        try await capture(host.main, "Expanded-1Row")

        host.organize(quick: true)
        s.add(Array(ids.prefix(6)))
        host.endEdit(save: true)
        try await pause(550)
        XCTAssertEqual(s.state.panel.appIDs.count, 6)
        try await capture(host.main, "Expanded-2Rows")

        let moreIds = Array(initial.appIDs.prefix(12))
        host.organize(quick: true)
        s.add(moreIds)
        host.endEdit(save: true)
        try await pause(550)
        XCTAssertEqual(s.state.panel.appIDs.count, 12)
        try await capture(host.main, "Expanded-3Rows")

        // 8b. Dock arrow offset comparison (left-biased / centered / right-biased) using real QuickPanelShape
        let dockDir = root.appendingPathComponent("03_Reports/Dock")
        try FileManager.default.createDirectory(at: dockDir, withIntermediateDirectories: true)
        let panelW = s.geometry.frame.width
        s.geometry = PanelGeometry(placement: QuickPanelPlacement(side: .bottom, frame: s.geometry.frame, tipOffset: 56, clearance: 10))
        try await pause(320)
        try await capture(host.main, "Arrow-Left", to: dockDir)
        s.geometry = PanelGeometry(placement: QuickPanelPlacement(side: .bottom, frame: s.geometry.frame, tipOffset: panelW * 0.5, clearance: 10))
        try await pause(320)
        try await capture(host.main, "Arrow-Center", to: dockDir)
        s.geometry = PanelGeometry(placement: QuickPanelPlacement(side: .bottom, frame: s.geometry.frame, tipOffset: panelW - 56, clearance: 10))
        try await pause(320)
        try await capture(host.main, "Arrow-Right", to: dockDir)

        // 9. Full Screen mode
        host.show(.full)
        try await pause(800)
        XCTAssertEqual(host.main?.frame.size, Windows.display.frame.size)
        try checkSearch(370, full: true)
        let fullWindow = try XCTUnwrap(host.main)
        let screen = try XCTUnwrap(fullWindow.screen)
        let field = try XCTUnwrap(host.searchField)
        func topClearance() -> CGFloat {
            let frame = fullWindow.convertToScreen(field.convert(field.bounds, to: nil))
            return screen.frame.maxY - frame.midY - 29
        }
        let safeTop = screen.safeAreaInsets.top
        let expectedBlock = FullScreenBlockMetrics.compute(
            screenSize: screen.frame.size,
            safeTop: safeTop,
            layout: s.layout,
            showNames: s.prefs.names,
            fontSize: s.prefs.font,
            showDots: s.prefs.dots
        )
        XCTAssertEqual(topClearance(), expectedBlock.searchTop, accuracy: 1.5)
        XCTAssertGreaterThanOrEqual(topClearance(), max(safeTop, 28) + 44)
        let originalTop = topClearance()
        s.fullScreenSafeTop = safeTop + 48
        try await pause()
        let shiftedBlock = FullScreenBlockMetrics.compute(
            screenSize: screen.frame.size,
            safeTop: safeTop + 48,
            layout: s.layout,
            showNames: s.prefs.names,
            fontSize: s.prefs.font,
            showDots: s.prefs.dots
        )
        XCTAssertEqual(topClearance(), shiftedBlock.searchTop, accuracy: 1.5)
        XCTAssertGreaterThan(topClearance(), originalTop)
        s.fullScreenSafeTop = safeTop
        try await pause()
        try await capture(host.main, "FullScreen")

        // 10. Settings (6 tabs + 3-mode thumbnail selector) & About
        host.show(.window)
        try await pause()
        host.preferences(about: false)
        try await pause(650)
        try await capture(host.settings, "Settings-General")
        host.settings?.appearance = NSAppearance(named: .darkAqua)
        host.settings?.setContentSize(CGSize(width: 720, height: 510))
        try await pause()
        try await capture(host.settings, "Settings-Dark-Min")
        if let w = host.settings {
            func sidebar(_ view: NSView) -> NSTableView? {
                if let list = view as? NSTableView, list.numberOfRows == 6 { return list }
                return view.subviews.lazy.compactMap(sidebar).first
            }
            if let root = w.contentView, let list = sidebar(root) {
                for (row, label) in [(1, "Appearance"), (2, "Presets"), (3, "Shortcuts"), (4, "Data")] {
                    list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    try await pause()
                    try await capture(w, "Settings-" + label)
                }
            }
        }
        host.settings?.close()
        setLanguage(2)
        host.preferences()
        try await pause()
        try await capture(host.settings, "Settings-English")
        host.settings?.close()
        setLanguage(1)

        host.preferences(about: true)
        try await pause(650)
        try await capture(host.settings, "Settings-About")
        host.settings?.close()

        host.closeSurfaces()
        XCTAssertTrue(s.flush())
    }
}
