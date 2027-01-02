import XCTest
import AppKit
import ScreenCaptureKit
@testable import OVIA

/// Process-local AppKit event delivery. No global event posting or hardware claims.
final class InteractionRuntimeTests: XCTestCase {
    @MainActor func testWindowDragAndScroll() async throws {
        continueAfterFailure = false
        let root = TestPaths.root
        let output = root.appendingPathComponent("03_Reports/Interaction")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let host = Controller()
        let s = Session(directory: root.appendingPathComponent("Work/GridEvents/\(UUID())"))
        host.s = s
        s.host = host
        s.start()
        s.state.preferences.pinned = true
        defer { host.closeSurfaces() }
        func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        for _ in 0..<100 where !s.index.ready { try await pause(100) }
        let layout = s.layout
        guard layout.pages.first?.count ?? 0 >= 3, layout.appIDs.count > 24 else {
            throw XCTSkip("Requires at least two pages of installed applications")
        }
        host.show(.window)
        try await pause(720)
        let window = try XCTUnwrap(host.main)
        let surface = try XCTUnwrap(window.contentView)
        func inputs(_ view: NSView) -> [GridInput.InputView] {
            if let grid = view as? GridInput.InputView { return [grid] }
            return view.subviews.flatMap(inputs)
        }
        let grid = try XCTUnwrap(inputs(surface).first)
        let content = try await SCShareableContent.currentProcess
        let own = try XCTUnwrap(content.windows.first { $0.windowID == window.windowNumber })
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width)
        config.height = Int(window.frame.height)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        func capture(_ name: String) async throws {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent(name + ".png"))
        }
        func wheel(_ dx: Int32, phase: Int64) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                             wheel1: 0, wheel2: dx, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            grid.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        }
        let quarter = Int32(grid.bounds.width / 4)
        try wheel(quarter, phase: 1)
        try await pause(80)
        try await capture("First-Resistance")
        try wheel(0, phase: 4)
        try await pause(320)
        XCTAssertEqual(s.page, 0)
        for step in 1...3 {
            try wheel(-quarter, phase: step == 1 ? 1 : 2)
            try await pause(80)
            try await capture("Swipe-\(step * 25)")
        }
        try wheel(quarter * 2, phase: 2)
        try wheel(0, phase: 8)
        try await pause(340)
        XCTAssertEqual(s.page, 0)
        try await capture("Swipe-Cancel")
        try wheel(-quarter * 2, phase: 1)
        try wheel(0, phase: 4)
        try await pause(340)
        XCTAssertEqual(s.page, 1)
        try await capture("Swipe-Settled")
        try wheel(quarter * 2, phase: 1)
        try wheel(0, phase: 4)
        try await pause(340)
        XCTAssertEqual(s.page, 0)

        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            let location = grid.convert(point, to: nil)
            if type == .leftMouseDown && s.folder == nil {
                XCTAssertTrue(surface.hitTest(location) === grid, "Window must hit grid before drag")
            }
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5))
            NSApp.sendEvent(event)
        }
        let source = grid.config.metrics.iconCenter(1)
        let target = grid.config.metrics.iconCenter(0)
        try mouse(.leftMouseDown, source)
        try await pause(70)
        try mouse(.leftMouseDragged, CGPoint(x: grid.bounds.maxX - 10, y: source.y))
        try await pause(1100)
        try await capture("Cross-Page-Drag")
        XCTAssertEqual(s.page, 1)
        XCTAssertTrue(GridInput.InputView.cancel(in: surface))
        try mouse(.leftMouseUp, target)
        try await pause(350)
        XCTAssertEqual(s.page, 0)
        XCTAssertEqual(s.layout, layout)
        for commit in [false, true] {
            try mouse(.leftMouseDown, source)
            try await pause(70)
            try mouse(.leftMouseDragged, target)
            try await pause(180)
            if commit { try await capture("Folder-Preparing") }
            try await pause(550)
            let folder = try XCTUnwrap(inputs(surface).compactMap { $0.config.insideFolderID }.first)
            XCTAssertEqual(s.layout, layout)
            if commit {
                try await capture("Folder-Before-Release")
                try mouse(.leftMouseUp, target)
                try await pause(360)
                XCTAssertEqual(s.folder, folder)
                XCTAssertEqual(s.layout.pages[0][0].id, folder)
                XCTAssertEqual(s.layout.pages[0][0].children, Array(layout.appIDs.prefix(2)))
                try await capture("Folder-After-Release")
                let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
                editor.selectAll(nil)
                editor.insertText("OVIA", replacementRange: editor.selectedRange())
                editor.insertNewline(nil)
                try await pause(240)
                XCTAssertEqual(s.layout.pages[0][0].name, "OVIA")
                try await capture("Folder-Renamed")
                let outside = CGPoint(x: 20, y: grid.bounds.midY)
                try mouse(.leftMouseDown, outside)
                try mouse(.leftMouseUp, outside)
                try await pause(400)
                XCTAssertNil(s.folder)
                try await capture("Folder-Closed")
                try mouse(.leftMouseDown, target)
                try mouse(.leftMouseUp, target)
                try await pause(400)
                XCTAssertEqual(s.folder, folder)
                try await capture("Folder-Reopened")
            } else {
                XCTAssertTrue(GridInput.InputView.cancel(in: surface))
                try mouse(.leftMouseUp, target)
                try await pause(360)
                XCTAssertEqual(s.layout, layout)
                XCTAssertNil(s.folder)
            }
        }
    }

    @MainActor func testFullScreenAndWindowFolderDragOutAutoDissolves() async throws {
        continueAfterFailure = false
        let root = TestPaths.root
        let dir = root.appendingPathComponent("Work/FolderDragOut/\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.pinned = true
        s.start()
        defer { host.closeSurfaces() }

        func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        for _ in 0..<100 where !s.index.ready { try await pause(50) }
        XCTAssertTrue(s.index.ready)
        let ids = Array(s.index.records.keys.prefix(4))
        XCTAssertEqual(ids.count, 4)

        func inputs(_ view: NSView) -> [GridInput.InputView] {
            if let grid = view as? GridInput.InputView { return [grid] }
            return view.subviews.flatMap(inputs)
        }

        for mode in [Mode.full, Mode.window] {
            let folderID = UUID()
            var layout = Layout(name: "FolderDragOut-\(mode.rawValue)", columns: 0, rows: 0)
            layout.pages = [[
                Tile(id: folderID, name: "Games", children: [ids[0], ids[1]]),
                Tile(id: ids[2]),
                Tile(id: ids[3])
            ]]
            layout.pageOrigins = [.manual]
            s.state.presets = [layout]
            s.state.current = layout.id
            s.state.primary = layout.id
            s.state.initialized = true

            host.show(mode)
            try await pause(450)
            let window = try XCTUnwrap(host.main, "Missing window for \(mode)")
            let surface = try XCTUnwrap(window.contentView)
            s.folder = folderID
            try await pause(450)

            let allInputs = inputs(surface)
            let mainInput = try XCTUnwrap(allInputs.first { $0.config.insideFolderID == nil }, "Missing main input for \(mode)")
            let folderInput = try XCTUnwrap(allInputs.first { $0.config.insideFolderID == folderID }, "Missing folder input for \(mode)")

            let icon0Win = folderInput.convert(folderInput.config.metrics.iconCenter(0), to: nil)
            XCTAssertTrue(surface.hitTest(icon0Win) === folderInput, "Folder icon0 must hit folderInput in \(mode)")

            let insideStep = NSPoint(x: icon0Win.x + 16, y: icon0Win.y)
            let folderWinRect = folderInput.convert(folderInput.bounds, to: nil)
            let tile2Win = mainInput.convert(mainInput.config.metrics.iconCenter(2), to: nil)
            // Guarantee the drop target lies well outside folderInput's expanded exit bounds
            let outsideTarget = folderWinRect.insetBy(dx: -30, dy: -30).contains(tile2Win)
                ? mainInput.convert(mainInput.config.metrics.iconCenter(0), to: nil)
                : tile2Win

            let t0 = ProcessInfo.processInfo.systemUptime
            surface.layoutSubtreeIfNeeded()
            window.makeFirstResponder(nil)
            func send(_ type: NSEvent.EventType, _ loc: NSPoint, _ dt: TimeInterval, _ num: Int) throws {
                let ev = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [],
                    timestamp: t0 + dt, windowNumber: window.windowNumber, context: nil, eventNumber: num, clickCount: 1, pressure: 0.5))
                window.sendEvent(ev)
            }

            try send(.leftMouseDown, icon0Win, 0.00, 1)
            try send(.leftMouseDragged, insideStep, 0.02, 2)
            try send(.leftMouseDragged, outsideTarget, 0.05, 3)
            try await pause(120)

            XCTAssertNotNil(folderInput.window, "folderInput must stay mounted mid-drag in \(mode)")
            XCTAssertFalse(mainInput.config.obscured, "mainInput must become unobscured when exiting folder in \(mode)")
            XCTAssertEqual(s.layout, layout, "Layout must not mutate before mouseUp in \(mode)")

            try send(.leftMouseUp, outsideTarget, 0.18, 4)
            try await pause(250)

            XCTAssertNil(s.folder, "Folder must close after dropping app outside in \(mode)")
            XCTAssertTrue(s.layout.pages[0].allSatisfy { !$0.isFolder }, "2-app folder must auto-dissolve when 1 app is dragged out in \(mode)")
            XCTAssertEqual(s.layout.appIDs.count, 4, "No apps may be lost in \(mode)")
            XCTAssertEqual(Set(s.layout.appIDs), Set(ids), "All 4 app identities must remain in \(mode)")
            XCTAssertTrue(s.layout.valid())

            s.undo(redo: false)
            XCTAssertEqual(s.layout, layout, "Undo must restore the 2-app folder in \(mode)")
            host.closeSurfaces()
        }
    }

    @MainActor func testCrossPageDragViaWindowEdgeAndScrollWheelForAppAndFolderWithUndo() async throws {
        continueAfterFailure = false
        let root = TestPaths.root
        let dir = root.appendingPathComponent("Work/CrossPageWheel/\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            InternalDragBridge.shared.clear()
            InternalDragBridge.shared.isLocalDragging = false
            try? FileManager.default.removeItem(at: dir)
        }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.state.preferences.pinned = true
        s.state.preferences.gaps = false
        s.start()
        defer { host.closeSurfaces() }

        func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        for _ in 0..<100 where !s.index.ready { try await pause(50) }
        XCTAssertTrue(s.index.ready)
        let ids = Array(s.index.records.keys.prefix(10))
        XCTAssertEqual(ids.count, 10)

        func findMainInput(_ view: NSView) -> GridInput.InputView? {
            if let grid = view as? GridInput.InputView, grid.config.insideFolderID == nil { return grid }
            for sub in view.subviews {
                if let found = findMainInput(sub) { return found }
            }
            return nil
        }

        // Verify across Window Mode, Full Screen Mode, and Dual-Window Organize Mode!
        enum SurfaceCase: String { case window, full, organize }
        for surfaceCase in [SurfaceCase.window, .full, .organize] {
            let folderID = UUID()
            let folderChildren = [ids[0], ids[1]]
            let page0SingleApp = ids[2]
            var layout = Layout(name: "CrossPage-\(surfaceCase.rawValue)", columns: 6, rows: 4)
            layout.pages = [
                [Tile(id: folderID, name: "Utilities", children: folderChildren), Tile(id: page0SingleApp), Tile(id: ids[3])],
                [Tile(id: ids[4]), Tile(id: ids[5]), Tile(id: ids[6])],
                [Tile(id: ids[7]), Tile(id: ids[8]), Tile(id: ids[9])]
            ]
            layout.pageOrigins = [.manual, .manual, .manual]
            s.state.presets = [layout]
            s.state.current = layout.id
            s.state.primary = layout.id
            s.state.initialized = true

            switch surfaceCase {
            case .window: host.show(.window)
            case .full: host.show(.full)
            case .organize: host.organize(quick: false)
            }
            try await pause(420)

            let window = try XCTUnwrap(host.main, "Missing main window for \(surfaceCase)")
            let surface = try XCTUnwrap(window.contentView)
            surface.layoutSubtreeIfNeeded()
            try await pause(50)
            surface.layoutSubtreeIfNeeded()
            window.makeFirstResponder(nil)
            let grid = try XCTUnwrap(findMainInput(surface), "Missing main grid for \(surfaceCase)")
            XCTAssertEqual(s.page, 0)

            func sendMouse(_ type: NSEvent.EventType, windowPoint: NSPoint, seq: Int) throws {
                let ev = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type,
                    location: windowPoint,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: seq,
                    clickCount: 1,
                    pressure: 0.5
                ))
                window.sendEvent(ev)
            }

            func sendDiscreteWheel(dy: Int32) throws {
                let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
                let ev = try XCTUnwrap(NSEvent(cgEvent: cg))
                grid.scrollWheel(with: ev)
            }

            // A) Drag SINGLE APP (index 1 on page 0) -> scroll wheel down twice to page 2 -> scroll wheel up once to page 1 -> release to drop!
            let beforeSingle = s.layout
            let appStart = grid.convert(grid.config.metrics.iconCenter(1), to: nil)
            let midHover = grid.convert(grid.config.metrics.iconCenter(1), to: nil)
            try sendMouse(.leftMouseDown, windowPoint: appStart, seq: 1)
            try sendMouse(.leftMouseDragged, windowPoint: NSPoint(x: appStart.x + 14, y: appStart.y), seq: 2)
            try await pause(40)
            XCTAssertTrue(grid.hasActiveDragScrollMonitor, "Drag scroll monitor must be active while dragging in \(surfaceCase)")

            try sendDiscreteWheel(dy: -1)
            try await pause(60)
            XCTAssertEqual(s.page, 1, "First wheel notch down while dragging must turn to page 1 in \(surfaceCase)")

            // Immediate duplicate wheel burst within cooldown must NOT multi-jump
            try sendDiscreteWheel(dy: -1)
            XCTAssertEqual(s.page, 1, "Cooldown must prevent accidental multi-page jump in \(surfaceCase)")

            try await pause(280)
            try sendDiscreteWheel(dy: -1)
            try await pause(60)
            XCTAssertEqual(s.page, 2, "Second wheel notch after cooldown must turn to page 2 in \(surfaceCase)")

            try await pause(120)
            try sendDiscreteWheel(dy: 1)
            try await pause(80)
            XCTAssertEqual(s.page, 1, "Opposite wheel notch up while dragging must turn back to page 1 in \(surfaceCase)")

            try sendMouse(.leftMouseUp, windowPoint: midHover, seq: 3)
            try await pause(120)
            XCTAssertFalse(grid.hasActiveDragScrollMonitor, "Drag scroll monitor must be removed after drop in \(surfaceCase)")
            XCTAssertFalse(InternalDragBridge.shared.isDraggingActive)
            XCTAssertFalse(s.layout.pages[0].map(\.id).contains(page0SingleApp), "Source page 0 must no longer contain moved app in \(surfaceCase)")
            XCTAssertTrue(s.layout.pages[1].map(\.id).contains(page0SingleApp), "Target page 1 must contain moved app in \(surfaceCase)")
            XCTAssertEqual(Set(s.layout.appIDs), Set(ids), "Zero lost or duplicated apps in \(surfaceCase)")
            XCTAssertTrue(s.layout.valid())

            // Command-Z Undo restores exact layout
            s.undo(redo: false)
            XCTAssertEqual(s.layout, beforeSingle, "Undo must restore single-app cross-page move in \(surfaceCase)")
            s.page = 0
            try await pause(80)

            // B) Drag ENTIRE FOLDER (index 0 on page 0) all the way into the window's RIGHT OUTER EDGE GUTTER (within 8pt of window border!)
            // verifying it neither gets hijacked by WindowResizeEdgeView nor prematurely exits into NSDraggingSession, turns to page 1, and commits cleanly!
            let beforeFolder = s.layout
            let folderStart = grid.convert(grid.config.metrics.iconCenter(0), to: nil)
            let rightWindowEdgePoint = NSPoint(x: surface.bounds.maxX - 8, y: folderStart.y)
            let targetSlotOnPage1 = grid.convert(grid.config.metrics.iconCenter(2), to: nil)

            try sendMouse(.leftMouseDown, windowPoint: folderStart, seq: 10)
            try sendMouse(.leftMouseDragged, windowPoint: NSPoint(x: folderStart.x + 16, y: folderStart.y), seq: 11)
            try sendMouse(.leftMouseDragged, windowPoint: rightWindowEdgePoint, seq: 12)
            try await pause(620)
            XCTAssertEqual(s.page, 1, "Dragging folder into right window edge gutter must turn to page 1 in \(surfaceCase)")

            try sendMouse(.leftMouseDragged, windowPoint: targetSlotOnPage1, seq: 13)
            try await pause(60)
            try sendMouse(.leftMouseUp, windowPoint: targetSlotOnPage1, seq: 14)
            try await pause(120)

            XCTAssertFalse(grid.hasActiveDragScrollMonitor)
            XCTAssertFalse(s.layout.pages[0].contains { $0.id == folderID }, "Folder must be removed from page 0 in \(surfaceCase)")
            let landedFolder = try XCTUnwrap(s.layout.pages[1].first { $0.id == folderID }, "Folder must land intact on page 1 in \(surfaceCase)")
            XCTAssertEqual(landedFolder.children, folderChildren, "Folder children must remain intact across pages in \(surfaceCase)")
            XCTAssertEqual(landedFolder.name, "Utilities")
            XCTAssertEqual(Set(s.layout.appIDs), Set(ids))
            XCTAssertTrue(s.layout.valid())

            s.undo(redo: false)
            XCTAssertEqual(s.layout, beforeFolder, "Undo must restore cross-page folder move in \(surfaceCase)")
            if surfaceCase == .organize {
                s.state.draft = nil
            }
            host.closeSurfaces()
        }
    }

    @MainActor func testContinuousMultiPageEdgeHoldAcrossWindowFullScreenAndOrganize() async throws {
        continueAfterFailure = false
        let root = TestPaths.root
        let dir = root.appendingPathComponent("Work/ContinuousEdgeHold/\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            InternalDragBridge.shared.clear()
            InternalDragBridge.shared.isLocalDragging = false
            try? FileManager.default.removeItem(at: dir)
        }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.state.preferences.pinned = true
        s.state.preferences.gaps = false
        s.start()
        defer { host.closeSurfaces() }

        func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
        for _ in 0..<100 where !s.index.ready { try await pause(50) }
        XCTAssertTrue(s.index.ready)
        let ids = Array(s.index.records.keys.prefix(10))
        XCTAssertEqual(ids.count, 10)

        func findMainInput(_ view: NSView) -> GridInput.InputView? {
            if let grid = view as? GridInput.InputView, grid.config.insideFolderID == nil { return grid }
            for sub in view.subviews {
                if let found = findMainInput(sub) { return found }
            }
            return nil
        }

        enum SurfaceCase: String { case window, full, organize }
        for surfaceCase in [SurfaceCase.window, .full, .organize] {
            let folderID = UUID()
            var layout = Layout(name: "ContinuousEdge-\(surfaceCase.rawValue)", columns: 6, rows: 4)
            layout.pages = [
                [Tile(id: folderID, name: "Tools", children: [ids[0], ids[1]]), Tile(id: ids[2])],
                [Tile(id: ids[3]), Tile(id: ids[4])],
                [Tile(id: ids[5]), Tile(id: ids[6])],
                [Tile(id: ids[7]), Tile(id: ids[8]), Tile(id: ids[9])]
            ]
            layout.pageOrigins = [.manual, .manual, .manual, .manual]
            s.state.presets = [layout]
            s.state.current = layout.id
            s.state.primary = layout.id
            s.state.initialized = true

            switch surfaceCase {
            case .window: host.show(.window)
            case .full: host.show(.full)
            case .organize: host.organize(quick: false)
            }
            try await pause(350)

            let window = try XCTUnwrap(host.main, "Missing window for \(surfaceCase)")
            let surface = try XCTUnwrap(window.contentView)
            surface.layoutSubtreeIfNeeded()
            try await pause(50)
            surface.layoutSubtreeIfNeeded()
            window.makeFirstResponder(nil)
            let grid = try XCTUnwrap(findMainInput(surface), "Missing main grid for \(surfaceCase)")
            XCTAssertEqual(s.page, 0)

            func sendMouse(_ type: NSEvent.EventType, windowPoint: NSPoint, seq: Int) throws {
                let ev = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type,
                    location: windowPoint,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: seq,
                    clickCount: 1,
                    pressure: 0.5
                ))
                window.sendEvent(ev)
            }

            // Pick up single app on page 0 (or folder in full screen to exercise both!)
            let pickIndex = surfaceCase == .full ? 0 : 1
            let startPt = grid.convert(grid.config.metrics.iconCenter(pickIndex), to: nil)
            let rightEdgePt = NSPoint(x: surface.bounds.maxX - 6, y: startPt.y)
            let leftEdgePt = NSPoint(x: 6, y: startPt.y)
            let safeCenterPt = grid.convert(grid.config.metrics.iconCenter(1), to: nil)

            try sendMouse(.leftMouseDown, windowPoint: startPt, seq: 1)
            try sendMouse(.leftMouseDragged, windowPoint: NSPoint(x: startPt.x + 14, y: startPt.y), seq: 2)
            try sendMouse(.leftMouseDragged, windowPoint: rightEdgePt, seq: 3)

            // Before initial delay (~0.46s), must remain on page 0
            try await pause(240)
            XCTAssertEqual(s.page, 0, "Must not turn before initial delay in \(surfaceCase)")

            // Hold motionless at right edge: turns continuously 0 -> 1 -> 2 -> 3
            for expectedPage in 1...3 {
                for _ in 0..<25 where s.page < expectedPage {
                    try await pause(50)
                }
                XCTAssertEqual(s.page, expectedPage, "Holding right edge must continuously reach page \(expectedPage) in \(surfaceCase)")
            }

            // Move out of edge hotzone to center -> must stop immediately and not advance to trailing blank page
            try sendMouse(.leftMouseDragged, windowPoint: safeCenterPt, seq: 4)
            try await pause(820)
            XCTAssertEqual(s.page, 3, "Leaving edge hotzone must immediately stop continuous paging in \(surfaceCase)")

            // Hold at left edge -> turns continuously back 3 -> 2 -> 1 -> 0 and stops cleanly at boundary 0
            try sendMouse(.leftMouseDragged, windowPoint: leftEdgePt, seq: 5)
            for expectedPage in [2, 1, 0] {
                for _ in 0..<25 where s.page > expectedPage {
                    try await pause(50)
                }
                XCTAssertEqual(s.page, expectedPage, "Holding left edge must continuously return to page \(expectedPage) in \(surfaceCase)")
            }
            try await pause(780)
            XCTAssertEqual(s.page, 0, "Holding at page 0 left boundary must never underflow in \(surfaceCase)")

            // Advance one page via right edge, drop at center, verify integrity
            try sendMouse(.leftMouseDragged, windowPoint: rightEdgePt, seq: 6)
            for _ in 0..<20 where s.page < 1 { try await pause(50) }
            XCTAssertEqual(s.page, 1)
            try sendMouse(.leftMouseDragged, windowPoint: safeCenterPt, seq: 7)
            try await pause(50)
            try sendMouse(.leftMouseUp, windowPoint: safeCenterPt, seq: 8)
            try await pause(100)

            XCTAssertEqual(Set(s.layout.appIDs), Set(ids), "Zero apps lost after multi-page hold drag in \(surfaceCase)")
            XCTAssertTrue(s.layout.valid())

            if surfaceCase == .organize {
                s.state.draft = nil
            }
            host.closeSurfaces()
        }
    }
}
