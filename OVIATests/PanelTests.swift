import XCTest
import SwiftUI
import ScreenCaptureKit
@testable import OVIA

final class PanelTests: XCTestCase {
    func testColumnsCompactAdaptation() {
        XCTAssertEqual([1, 2, 3, 4, 5, 6, 15, 16, 25, 36, 49, 64, 81, 100].map(QuickPanelPositioner.columns(for:)),
                       [1, 2, 3, 4, 5, 5, 5, 6, 7, 8, 9, 10, 11, 12])

        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        func size(_ count: Int) -> CGSize {
            QuickPanelPositioner.panelSize(appCount: count, iconSize: 64, density: 1,
                                           fixedColumns: 0, visibleFrame: visible, side: .bottom)
        }
        // Width strictly grows for 1 → 5
        for n in 1..<5 {
            XCTAssertGreaterThan(size(n + 1).width, size(n).width, "Width should grow from \(n) to \(n + 1)")
        }
        // Monotonic non-shrinking width & height across 1 → 110 apps, scaling width smoothly beyond 5 columns
        for n in 5..<110 {
            XCTAssertGreaterThanOrEqual(size(n + 1).width, size(n).width, "Width must not shrink at \(n) -> \(n + 1)")
            XCTAssertGreaterThanOrEqual(size(n + 1).height, size(n).height, "Height must not shrink at \(n) -> \(n + 1)")
        }
        XCTAssertGreaterThan(size(6).height, size(5).height)
        XCTAssertGreaterThan(size(16).width, size(15).width)
        XCTAssertGreaterThan(size(36).width, size(25).width)
        XCTAssertGreaterThan(size(82).width, size(48).width)
    }

    func testFitAndOrientationOnNegativeMultiDisplay() {
        let screen = CGRect(x: -1440, y: 80, width: 1440, height: 900)
        for (x, y, side) in [(-1439, 410, Side.left), (-1, 440, .right), (-20, 81, .bottom)] {
            let g = PanelGeometry(screen: screen, visible: screen, point: CGPoint(x: x, y: y), size: CGSize(width: 480, height: 500))
            XCTAssertEqual(g.side, side)
            XCTAssertTrue(screen.contains(g.frame))
        }
    }

    func testPanelFitsAboveBottomDockNearLeftCornerWithArrowSafeInset() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 760)
        let g = PanelGeometry(screen: screen,
                              visible: CGRect(x: 0, y: 66, width: 1200, height: 660),
                              point: CGPoint(x: 18, y: 32),
                              size: CGSize(width: 420, height: 260))
        XCTAssertEqual(g.side, .bottom)
        XCTAssertTrue(screen.contains(g.frame))
        XCTAssertGreaterThan(g.frame.minY, 66)
        XCTAssertGreaterThanOrEqual(g.tip, QuickPanelPositioner.arrowSafeInset)
        XCTAssertLessThanOrEqual(g.tip, g.frame.width - QuickPanelPositioner.arrowSafeInset)
    }

    func testDockMagnificationNeverJumpsVerticalBaseline() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 66, width: 1440, height: 806)
        let config = DockConfiguration(orientation: .bottom, tileSize: 48, magnificationEnabled: true, largeSize: 110, autoHide: false)
        let size = QuickPanelPositioner.panelSize(appCount: 6, iconSize: 64, density: 1, fixedColumns: 0, visibleFrame: visible, side: .bottom)
        let oviaX: CGFloat = 720

        // 1. Estimated model: resting cursor far away (48pt tile) vs cursor directly on OVIA (110pt magnified)
        let restAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                              triggerPoint: CGPoint(x: oviaX, y: 32),
                                                              cursorPoint: CGPoint(x: 100, y: 600),
                                                              configuration: config)
        let restPlacement = QuickPanelPositioner.resolve(anchor: restAnchor, size: size)

        let magAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                             triggerPoint: CGPoint(x: oviaX, y: 32),
                                                             cursorPoint: CGPoint(x: oviaX, y: 30),
                                                             configuration: config)
        let magPlacement = QuickPanelPositioner.resolve(anchor: magAnchor, size: size)

        let expectedBottomY = visible.minY + max(QuickPanelPositioner.defaultClearance, QuickPanelPositioner.screenMargin)
        XCTAssertEqual(restPlacement.frame.minY, expectedBottomY, accuracy: 0.5)
        XCTAssertEqual(magPlacement.frame.minY, restPlacement.frame.minY, accuracy: 0.001,
                       "Bubble vertical baseline y MUST NOT jump upward when Dock magnification swells tile from 48pt to 110pt")
        XCTAssertEqual(magPlacement.frame.midX, oviaX, accuracy: 0.5,
                       "Horizontal midX must remain accurately centered on OVIA's Dock icon")
        // Also verify with larger clearance (18pt > screenMargin 12pt) so shelfTop + clearance governs directly
        let clearRest = QuickPanelPositioner.resolve(anchor: restAnchor, size: size, clearance: 18)
        let clearMag = QuickPanelPositioner.resolve(anchor: magAnchor, size: size, clearance: 18)
        XCTAssertEqual(clearRest.frame.minY, visible.minY + 18, accuracy: 0.5)
        XCTAssertEqual(clearMag.frame.minY, clearRest.frame.minY, accuracy: 0.001)

        // 2. Direct Accessibility-sourced magnified AX rect (48pt resting vs 110pt swollen AX frame): y stays 100% identical!
        let axRest = DockAnchor(
            screenFrame: screen,
            visibleFrame: visible,
            side: .bottom,
            baseCenter: CGPoint(x: oviaX, y: 32),
            currentCenter: CGPoint(x: oviaX, y: 32),
            currentIconRect: CGRect(x: oviaX - 24, y: 8, width: 48, height: 48),
            obstacleEdge: 56,
            dockThickness: 66,
            source: .accessibilityExact
        )
        let axMagnified = DockAnchor(
            screenFrame: screen,
            visibleFrame: visible,
            side: .bottom,
            baseCenter: CGPoint(x: oviaX, y: 63),
            currentCenter: CGPoint(x: oviaX, y: 63),
            currentIconRect: CGRect(x: oviaX - 55, y: 8, width: 110, height: 110),
            obstacleEdge: 126,
            dockThickness: 66,
            source: .accessibilityExact
        )
        let axRestResolved = QuickPanelPositioner.resolve(anchor: axRest, size: size)
        let axMagResolved = QuickPanelPositioner.resolve(anchor: axMagnified, size: size)
        XCTAssertEqual(axMagResolved.frame.minY, axRestResolved.frame.minY, accuracy: 0.001,
                       "Live AX magnified icon height (110pt vs 48pt) must NEVER push the bubble upward")
        XCTAssertEqual(axMagResolved.frame.midX, axRestResolved.frame.midX, accuracy: 0.001)

        // 3. Left and Right Dock orientations are equally immune to 48pt -> 110pt magnification swells
        let edgeOffset = max(QuickPanelPositioner.defaultClearance, QuickPanelPositioner.screenMargin)
        let leftVis = CGRect(x: 66, y: 0, width: 1374, height: 872)
        let leftMag = DockAnchor(screenFrame: screen, visibleFrame: leftVis, side: .left,
                                 baseCenter: CGPoint(x: 63, y: 450), currentCenter: CGPoint(x: 63, y: 450),
                                 currentIconRect: CGRect(x: 8, y: 395, width: 110, height: 110),
                                 obstacleEdge: 124, dockThickness: 66, source: .accessibilityExact)
        let leftResolved = QuickPanelPositioner.resolve(anchor: leftMag, size: CGSize(width: 280, height: 220))
        XCTAssertEqual(leftResolved.frame.minX, leftVis.minX + edgeOffset, accuracy: 0.5)

        let rightVis = CGRect(x: 0, y: 0, width: 1374, height: 872)
        let rightMag = DockAnchor(screenFrame: screen, visibleFrame: rightVis, side: .right,
                                  baseCenter: CGPoint(x: 1377, y: 450), currentCenter: CGPoint(x: 1377, y: 450),
                                  currentIconRect: CGRect(x: 1322, y: 395, width: 110, height: 110),
                                  obstacleEdge: 1316, dockThickness: 66, source: .accessibilityExact)
        let rightResolved = QuickPanelPositioner.resolve(anchor: rightMag, size: CGSize(width: 280, height: 220))
        XCTAssertEqual(rightResolved.frame.maxX, rightVis.maxX - edgeOffset, accuracy: 0.5)
    }

    func testEstimatedPointerTracksExpansionBeyondImmediateNeighbor() {
        let config = DockConfiguration(orientation: .bottom, tileSize: 44, magnificationEnabled: true,
                                       largeSize: 90, autoHide: false)
        let shift = config.lateralShiftForAnchor(anchorCoord: 720, cursorCoord: 630)
        XCTAssertGreaterThan(shift, 30)
        XCTAssertEqual(shift, -config.lateralShiftForAnchor(anchorCoord: 720, cursorCoord: 810), accuracy: 0.01)
        XCTAssertEqual(config.lateralShiftForAnchor(anchorCoord: 720, cursorCoord: 720), 0)
        XCTAssertEqual(config.lateralShiftForAnchor(anchorCoord: 720, cursorCoord: 20), 0)
    }

    func testArrowFollowsEstimatedCenterAndReturnsToRest() {
        let screen = CGRect(x: -1440, y: 40, width: 1440, height: 900)
        let size = CGSize(width: 480, height: 220)
        for side in [DockSide.bottom, .left, .right] {
            let config = DockConfiguration(orientation: side, tileSize: 44, magnificationEnabled: true,
                                           largeSize: 96, autoHide: false)
            let resting = CGPoint(x: screen.midX, y: screen.midY)
            let trigger = side == .bottom ? CGPoint(x: resting.x, y: 70)
                : CGPoint(x: side == .left ? -1410 : -30, y: resting.y)
            var origin: CGFloat?
            for offset: CGFloat in [0, -60, 60, 0] {
                let cursor = side == .bottom ? CGPoint(x: trigger.x + offset, y: trigger.y)
                    : CGPoint(x: trigger.x, y: trigger.y + offset)
                let anchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: screen,
                    triggerPoint: trigger, cursorPoint: offset == 0 ? resting : cursor, configuration: config)
                let placement = QuickPanelPositioner.resolve(anchor: anchor, size: size, stabilizedAxisOrigin: origin)
                let frame = placement.frame
                origin = side == .bottom ? frame.minX : frame.minY
                let target = side == .bottom ? frame.minX + placement.tipOffset : frame.maxY - placement.tipOffset
                XCTAssertEqual(target, anchor.axisCoordinate, accuracy: 0.5)
                let path = QuickPanelShape(edge: side, tip: placement.tipOffset).path(in: CGRect(origin: .zero, size: size))
                let tip = side == .bottom ? CGPoint(x: placement.tipOffset, y: size.height - 3)
                    : CGPoint(x: side == .left ? 3 : size.width - 3, y: placement.tipOffset)
                XCTAssertTrue(path.contains(tip))
                XCTAssertFalse(path.contains(side == .bottom ? CGPoint(x: 60, y: tip.y) : CGPoint(x: tip.x, y: 60)))
            }
        }
    }

    @MainActor func testPanelDoesNotAddSecondWindowShadowAndLocksMovement() {
        let panel = Windows.make(.quick, frame: CGRect(x: 100, y: 100, width: 480, height: 140))
        defer { panel.close() }
        XCTAssertFalse(panel.hasShadow)
        XCTAssertFalse(panel.isMovable)
        XCTAssertFalse(panel.isMovableByWindowBackground)
    }

    func testLeftAndRightDockOrientations() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 280, height: 220)
        let leftConfig = DockConfiguration(orientation: .left, tileSize: 44, magnificationEnabled: false, largeSize: 44, autoHide: false)
        let leftVisible = CGRect(x: 62, y: 0, width: 1378, height: 872)
        let leftAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: leftVisible,
                                                              triggerPoint: CGPoint(x: 30, y: 450),
                                                              cursorPoint: CGPoint(x: 30, y: 450),
                                                              configuration: leftConfig)
        let leftPlacement = QuickPanelPositioner.resolve(anchor: leftAnchor, size: size)
        XCTAssertEqual(leftPlacement.side, .left)
        XCTAssertGreaterThan(leftPlacement.frame.minX, leftVisible.minX)

        let rightConfig = DockConfiguration(orientation: .right, tileSize: 44, magnificationEnabled: false, largeSize: 44, autoHide: false)
        let rightVisible = CGRect(x: 0, y: 0, width: 1378, height: 872)
        let rightAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: rightVisible,
                                                               triggerPoint: CGPoint(x: 1410, y: 450),
                                                               cursorPoint: CGPoint(x: 1410, y: 450),
                                                               configuration: rightConfig)
        let rightPlacement = QuickPanelPositioner.resolve(anchor: rightAnchor, size: size)
        XCTAssertEqual(rightPlacement.side, .right)
        XCTAssertLessThan(rightPlacement.frame.maxX, rightVisible.maxX)
    }

    @MainActor func testQuickPanelOrganizeLockedBaselineAndMonotonicCanvasGrowth() async throws {
        let dir = TestPaths.unique("QuickOrganizeLockedBaseline")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        let appIDs = Array(s.index.records.keys.prefix(11))
        XCTAssertEqual(appIDs.count, 11)
        defer { host.closeSurfaces() }

        host.organize(quick: true)
        try await Task.sleep(for: .milliseconds(250))
        let panel = try XCTUnwrap(host.main as? LauncherPanel)
        let lib = try XCTUnwrap(host.library)
        panel.resetSetFrameCallCount()

        if let screen = panel.screen, screen.visibleFrame.height >= 800 {
            XCTAssertGreaterThanOrEqual(lib.frame.minY, panel.frame.maxY - 1,
                                        "Unorganized window must sit cleanly above the locked Quick Panel & 4-icon capsule")
        }

        let lockedPanelFrame = panel.frame
        let lockedBubbleMinY = s.geometry.frame.minY
        let lockedBubbleMidX = s.geometry.frame.midX

        // 0 -> 1 -> 2 -> 3 -> 4 -> 5 -> 6: visible bubble widens and grows to 2 rows while
        // vertical baseline minY, horizontal midX, and outer NSPanel frame stay 100% locked!
        var prevWidth = s.geometry.frame.width
        for i in 0..<5 {
            s.add([appIDs[i]])
            XCTAssertEqual(s.layout.appIDs.count, i + 1)
            if i >= 1 {
                XCTAssertGreaterThan(s.geometry.frame.width, prevWidth, "Bubble width must grow at count \(i + 1)")
            }
            prevWidth = s.geometry.frame.width
            XCTAssertEqual(s.geometry.frame.minY, lockedBubbleMinY, accuracy: 0.5, "Vertical baseline must stay locked")
            XCTAssertEqual(s.geometry.frame.midX, lockedBubbleMidX, accuracy: 1.0, "Horizontal center must stay locked")
            XCTAssertEqual(panel.frame, lockedPanelFrame, "Outer NSPanel stays stationary across 0->5")
            XCTAssertEqual(panel.setFrameCallCount, 0)
        }

        let oneRowHeight = s.geometry.frame.height
        s.add([appIDs[5]])
        XCTAssertEqual(s.layout.appIDs.count, 6)
        XCTAssertGreaterThan(s.geometry.frame.height, oneRowHeight + 60, "5->6 must grow visible bubble to 2 rows")
        XCTAssertEqual(s.geometry.frame.minY, lockedBubbleMinY, accuracy: 0.5, "5->6 must preserve exact locked bottom baseline")
        XCTAssertEqual(panel.setFrameCallCount, 0, "Pre-allocated 2-row canvas requires ZERO setFrame calls across 0->6")

        // 10 -> 11 grows outer canvas monotonically to 3 rows while keeping exact bottom baseline minY
        s.add(Array(appIDs[6..<10]))
        let twoRowHeight = s.geometry.frame.height
        s.add([appIDs[10]])
        XCTAssertEqual(s.layout.appIDs.count, 11)
        XCTAssertGreaterThan(s.geometry.frame.height, twoRowHeight + 60, "10->11 must grow visible bubble to 3 rows")
        XCTAssertEqual(s.geometry.frame.minY, lockedBubbleMinY, accuracy: 0.5, "3-row growth must keep exact bottom baseline")
    }

    @MainActor func testQuickPanelPlusMinusBadgesReorderUndoCancelAndLockedEmptyDrag() async throws {
        func findViews<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for sub in view.subviews { found.append(contentsOf: findViews(of: type, in: sub)) }
            return found
        }

        let dir = TestPaths.unique("QuickBadgesInteraction")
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
        // Pure built-in macOS system applications sandbox only!
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        // Hide any non-system apps in the draft so sandboxed verification screenshots show strictly built-in macOS system apps!
        let nonSystemIDs = Set(s.index.records.values.filter { !InitialLayout.isSystemApp($0) }.map(\.id))
        s.state.panel.hidden = nonSystemIDs
        let sortedSystemIDs = s.index.records.values
            .filter { $0.available && !$0.filtered && InitialLayout.isSystemApp($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.id)
        let appIDs = Array(sortedSystemIDs.prefix(7))
        XCTAssertEqual(appIDs.count, 7)
        defer { host.closeSurfaces() }

        // Seed 1 initial app so we can also verify Cancel lossless restoration
        s.state.panel.pages = [[Tile(id: appIDs[0])]]
        host.organize(quick: true)
        try await Task.sleep(for: .milliseconds(320))

        let panel = try XCTUnwrap(host.main as? LauncherPanel)
        let lib = try XCTUnwrap(host.library)
        let panelSurface = try XCTUnwrap(panel.contentView)
        let libSurface = try XCTUnwrap(lib.contentView)
        panelSurface.layoutSubtreeIfNeeded()
        libSurface.layoutSubtreeIfNeeded()

        // 1. Scope check: Expanded Mode Organize MUST NOT mount cross-window drag overlays in LibraryView,
        // and MUST enable `-` remove badges in GridInput while locking panel movement.
        XCTAssertTrue(findViews(of: LibraryTileDragSource.SourceView.self, in: libSurface).isEmpty,
                      "Expanded Mode Organize LibraryView must use `+` buttons without cross-window drag sources")
        XCTAssertTrue(findViews(of: LibraryDropDestination.DropView.self, in: libSurface).isEmpty,
                      "Expanded Mode Organize LibraryView must not mount cross-window drop receiver")
        let initialInput = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: panelSurface).first)
        XCTAssertTrue(initialInput.config.showQuickRemoveBadges, "Expanded Organize must show `-` badges")
        XCTAssertFalse(initialInput.config.canCrossWindowDrag, "Expanded Organize must disable cross-window drag")
        XCTAssertNil(panelSurface.hitTest(NSPoint(x: 16, y: panelSurface.bounds.height - 16)),
                     "Unused transparent canvas area must pass clicks through")

        // 2. Dragging empty bubble space MUST NOT move the locked panel window!
        let lockedWinOrigin = panel.frame.origin
        let emptyBubbleLocal = CGPoint(x: 12, y: initialInput.bounds.midY)
        let emptyBubbleWin = initialInput.convert(emptyBubbleLocal, to: nil)
        let tDrag = ProcessInfo.processInfo.systemUptime
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: emptyBubbleWin, modifierFlags: [],
            timestamp: tDrag, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5)))
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: emptyBubbleWin.x + 80, y: emptyBubbleWin.y + 60), modifierFlags: [],
            timestamp: tDrag + 0.03, windowNumber: panel.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0.5)))
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: emptyBubbleWin.x + 80, y: emptyBubbleWin.y + 60), modifierFlags: [],
            timestamp: tDrag + 0.06, windowNumber: panel.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0.5)))
        XCTAssertEqual(panel.frame.origin.x, lockedWinOrigin.x, accuracy: 0.01, "Empty-area drag must never move Quick Panel X")
        XCTAssertEqual(panel.frame.origin.y, lockedWinOrigin.y, accuracy: 0.01, "Empty-area drag must never move Quick Panel Y")

        // 3. Scroll Unorganized library down, add apps via `+` action (1 -> 2 -> 3 -> 4 -> 5 -> 6),
        // and verify library scroll offset does NOT snap back to top (0)!
        if let libScroll = findViews(of: NSScrollView.self, in: libSurface).first,
           let doc = libScroll.documentView,
           doc.bounds.height > libScroll.contentView.bounds.height + 60 {
            libScroll.contentView.scroll(to: NSPoint(x: 0, y: 54))
            libScroll.reflectScrolledClipView(libScroll.contentView)
            XCTAssertGreaterThan(libScroll.contentView.bounds.origin.y, 40)
            for idx in 1...5 {
                s.add([appIDs[idx]])
            }
            try await Task.sleep(for: .milliseconds(120))
            libSurface.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(libScroll.contentView.bounds.origin.y, 20,
                                 "Adding apps via `+` must preserve Unorganized scroll position without snapping to 0")
        } else {
            for idx in 1...5 {
                s.add([appIDs[idx]])
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        XCTAssertEqual(s.layout.appIDs, Array(appIDs.prefix(6)))

        // Capture sandboxed visual verification screenshots (system apps only!) of both `+` library and `-` bubble
        let reportDir = TestPaths.root.appendingPathComponent("03_Reports/QuickBadges")
        try? FileManager.default.createDirectory(at: reportDir, withIntermediateDirectories: true)
        func captureWindowWhiteBackdrop(_ win: NSWindow, name: String) async throws {
            let content = try await SCShareableContent.currentProcess
            guard let scWin = content.windows.first(where: { $0.windowID == CGWindowID(win.windowNumber) }) else { return }
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let scale = (win.screen ?? NSScreen.screens[0]).backingScaleFactor
            let cfg = SCStreamConfiguration()
            cfg.ignoreShadowsSingleWindow = false
            cfg.showsCursor = false
            cfg.width = max(1, Int((filter.contentRect.width * scale).rounded()))
            cfg.height = max(1, Int((filter.contentRect.height * scale).rounded()))
            let rawCG = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            if let ctx = CGContext(
                data: nil, width: rawCG.width, height: rawCG.height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: rawCG.width, height: rawCG.height))
                ctx.draw(rawCG, in: CGRect(x: 0, y: 0, width: rawCG.width, height: rawCG.height))
                if let out = ctx.makeImage(),
                   let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) {
                    try? png.write(to: reportDir.appendingPathComponent("\(name).png"))
                }
            }
        }
        try await Task.sleep(for: .milliseconds(220))
        try await captureWindowWhiteBackdrop(lib, name: "Sandbox-Library-Plus-Badges")
        try await captureWindowWhiteBackdrop(panel, name: "Sandbox-QuickBubble-Minus-Badges")

        // 4. Click `-` corner badge on slot 5 (2nd row) and slot 1 via real NSEvent mouse clicks -> 6 -> 5 -> 4!
        for removeSlot in [5, 1] {
            panelSurface.layoutSubtreeIfNeeded()
            let input = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: panelSurface).first)
            let expectedRemovedID = s.layout.appIDs[removeSlot]
            let badgeLocal = input.quickRemoveBadgeCenter(for: removeSlot)
            XCTAssertEqual(input.quickRemoveBadgeIndex(at: badgeLocal), removeSlot)
            let badgeWin = input.convert(badgeLocal, to: nil)
            let tClick = ProcessInfo.processInfo.systemUptime
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: badgeWin, modifierFlags: [],
                timestamp: tClick, windowNumber: panel.windowNumber, context: nil, eventNumber: 10 + removeSlot, clickCount: 1, pressure: 0.5)))
            // Slight 6pt pointer jitter inside the 26x26pt hit target must NOT lift the tile into a drag!
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: badgeWin.x + 4, y: badgeWin.y - 3), modifierFlags: [],
                timestamp: tClick + 0.02, windowNumber: panel.windowNumber, context: nil, eventNumber: 20 + removeSlot, clickCount: 1, pressure: 0.5)))
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: badgeWin.x + 4, y: badgeWin.y - 3), modifierFlags: [],
                timestamp: tClick + 0.04, windowNumber: panel.windowNumber, context: nil, eventNumber: 30 + removeSlot, clickCount: 1, pressure: 0.5)))
            try await Task.sleep(for: .milliseconds(80))
            XCTAssertFalse(s.layout.appIDs.contains(expectedRemovedID), "Clicking `-` badge must immediately remove app back to Unorganized")
        }
        XCTAssertEqual(s.layout.appIDs.count, 4)

        // 5. Command-Z Undo restores both `-` removals step-by-step back to 6 apps!
        s.undo(redo: false)
        XCTAssertEqual(s.layout.appIDs.count, 5)
        s.undo(redo: false)
        XCTAssertEqual(s.layout.appIDs, Array(appIDs.prefix(6)))
        try await Task.sleep(for: .milliseconds(100))

        // 6. Lightweight in-bubble drag reorder (slot 0 -> slot 2) commits cleanly and supports Undo
        panelSurface.layoutSubtreeIfNeeded()
        let reorderInput = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: panelSurface).first)
        let p0 = reorderInput.convert(reorderInput.config.metrics.iconCenter(0), to: nil)
        let p2 = reorderInput.convert(reorderInput.config.metrics.iconCenter(2), to: nil)
        let beforeReorder = s.layout.appIDs
        let tReorder = ProcessInfo.processInfo.systemUptime
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: p0, modifierFlags: [],
            timestamp: tReorder, windowNumber: panel.windowNumber, context: nil, eventNumber: 50, clickCount: 1, pressure: 0.5)))
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: p0.x + 18, y: p0.y), modifierFlags: [],
            timestamp: tReorder + 0.02, windowNumber: panel.windowNumber, context: nil, eventNumber: 51, clickCount: 1, pressure: 0.5)))
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: p2, modifierFlags: [],
            timestamp: tReorder + 0.04, windowNumber: panel.windowNumber, context: nil, eventNumber: 52, clickCount: 1, pressure: 0.5)))
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: p2, modifierFlags: [],
            timestamp: tReorder + 0.06, windowNumber: panel.windowNumber, context: nil, eventNumber: 53, clickCount: 1, pressure: 0.5)))
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertNotEqual(s.layout.appIDs, beforeReorder, "In-bubble drag reorder must commit")
        XCTAssertEqual(Set(s.layout.appIDs), Set(beforeReorder))
        s.undo(redo: false)
        XCTAssertEqual(s.layout.appIDs, beforeReorder, "Undo must restore pre-reorder sequence")

        // 7. Discard draft (`endEdit(save: false)`) losslessly restores the original 1-app panel,
        // and non-editing Expanded Mode hides `-` badges!
        host.endEdit(save: false)
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertFalse(s.editing)
        XCTAssertEqual(s.state.panel.appIDs, [appIDs[0]], "Discarding draft must preserve original panel untouched")
        if let livePanelSurface = host.main?.contentView,
           let liveInput = findViews(of: GridInput.InputView.self, in: livePanelSurface).first {
            XCTAssertFalse(liveInput.config.showQuickRemoveBadges, "Live non-editing Expanded Mode must NEVER show `-` badges")
        }
    }

    @MainActor func testMainCanvasDualWindowOrganizeSupportsCrossWindowDragAndQuickBadges() async throws {
        func findViews<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for sub in view.subviews { found.append(contentsOf: findViews(of: type, in: sub)) }
            return found
        }

        let dir = TestPaths.unique("MainOrganizeWithBadges")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        defer { host.closeSurfaces() }

        // Start main-canvas dual-window Organize (`quick: false`) with 2 existing pages so we can
        // verify `+` adds directly to the CURRENT visible page (`s.page == 0`) while keeping full drag-and-drop!
        let allSysIDs = Array(s.index.records.keys.sorted { $0.uuidString < $1.uuidString })
        XCTAssertGreaterThanOrEqual(allSysIDs.count, 8)
        var multiPage = Layout(name: "DualOrganize", columns: 6, rows: 4)
        multiPage.pages = [
            [Tile(id: allSysIDs[0]), Tile(id: allSysIDs[1])],
            [Tile(id: allSysIDs[2]), Tile(id: allSysIDs[3])]
        ]
        multiPage.pageOrigins = [.manual, .manual]
        s.state.presets = [multiPage]
        s.state.current = multiPage.id
        s.state.primary = multiPage.id
        s.state.initialized = true

        host.organize(quick: false, empty: false)
        try await Task.sleep(for: .milliseconds(300))

        let mainWin = try XCTUnwrap(host.main)
        let libWin = try XCTUnwrap(host.library)
        let mainSurface = try XCTUnwrap(mainWin.contentView)
        let libSurface = try XCTUnwrap(libWin.contentView)
        mainSurface.layoutSubtreeIfNeeded()
        libSurface.layoutSubtreeIfNeeded()

        // Main-canvas Organize keeps full AppKit cross-window drag sources & drop destination AND shows `+` / `-` badges!
        let libSources = findViews(of: LibraryTileDragSource.SourceView.self, in: libSurface)
        XCTAssertFalse(libSources.isEmpty)
        XCTAssertFalse(findViews(of: LibraryDropDestination.DropView.self, in: libSurface).isEmpty)
        let mainInput = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: mainSurface).first)
        XCTAssertTrue(mainInput.config.showQuickRemoveBadges)
        XCTAssertTrue(mainInput.config.canCrossWindowDrag)
        XCTAssertEqual(s.page, 0)

        // 1. Click `+` badge on the first unorganized app in LibraryWindow while viewing Page 0:
        //    must add directly onto Page 0 (NOT Page 1!) and keep `s.page == 0`!
        let firstSource = try XCTUnwrap(libSources.first)
        let addedAppID = try XCTUnwrap(firstSource.config.payloadIDs.first)
        let plusWinPt = firstSource.convert(firstSource.addBadgeCenter(), to: nil)
        for (t, seq) in [(NSEvent.EventType.leftMouseDown, 81), (.leftMouseUp, 82)] {
            let ev = try XCTUnwrap(NSEvent.mouseEvent(
                with: t, location: plusWinPt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: libWin.windowNumber, context: nil,
                eventNumber: seq, clickCount: 1, pressure: 0.5
            ))
            libWin.sendEvent(ev)
        }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(s.page, 0, "Clicking `+` on Page 0 must stay on Page 0")
        XCTAssertEqual(s.layout.pages[0].map(\.id), [allSysIDs[0], allSysIDs[1], addedAppID],
                       "Clicking `+` in Main-Canvas Organize must add directly to the current page (Page 0)")
        XCTAssertEqual(s.layout.pages[1].map(\.id), [allSysIDs[2], allSysIDs[3]],
                       "Other pages (Page 1) must remain untouched")

        // 2. Click `-` badge on `allSysIDs[0]` on Main Canvas Page 0: removes it back to Unorganized!
        mainSurface.layoutSubtreeIfNeeded()
        let updatedMainInput = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: mainSurface).first)
        let minusWinPt = updatedMainInput.convert(updatedMainInput.quickRemoveBadgeCenter(for: 0), to: nil)
        for (t, seq) in [(NSEvent.EventType.leftMouseDown, 83), (.leftMouseUp, 84)] {
            let ev = try XCTUnwrap(NSEvent.mouseEvent(
                with: t, location: minusWinPt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mainWin.windowNumber, context: nil,
                eventNumber: seq, clickCount: 1, pressure: 0.5
            ))
            mainWin.sendEvent(ev)
        }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(s.layout.pages[0].map(\.id), [allSysIDs[1], addedAppID],
                       "Clicking `-` on Main Canvas must remove that tile back to Unorganized")

        // 3. Normal non-editing Window Mode NEVER shows `-` badges
        host.endEdit(save: false)
        host.show(.window)
        try await Task.sleep(for: .milliseconds(200))
        let liveWinInput = try XCTUnwrap(findViews(of: GridInput.InputView.self, in: try XCTUnwrap(host.main?.contentView)).first)
        XCTAssertFalse(liveWinInput.config.showQuickRemoveBadges, "Non-editing Window Mode must never show `-` badges")
    }

    func testMultiOVIADockSlotDisambiguationPrefersRunningBundleURLOverInstalledAndDownloads() {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visible = CGRect(x: 0, y: 58, width: 2560, height: 1354)
        let cfg = DockConfiguration(orientation: .bottom, tileSize: 40, magnificationEnabled: true, largeSize: 80, autoHide: false)

        let installedURL = URL(fileURLWithPath: "/Applications/OVIA.app").resolvingSymlinksInPath().standardizedFileURL
        let localTrialSymlinkURL = URL(fileURLWithPath: "/tmp/ovia-build7-local/OVIA.app")
        let localTrialCanonicalURL = URL(fileURLWithPath: "/private/tmp/ovia-build7-local/OVIA.app").resolvingSymlinksInPath().standardizedFileURL

        let persistent: [DockTileSnapshot] = [
            DockTileSnapshot(url: URL(fileURLWithPath: "/System/Applications/Notes.app"), bundleIdentifier: "com.apple.Notes", label: "Notes", isRunning: false),
            DockTileSnapshot(url: URL(fileURLWithPath: "/System/Applications/Calculator.app"), bundleIdentifier: "com.apple.calculator", label: "Calculator", isRunning: false),
            DockTileSnapshot(url: installedURL, bundleIdentifier: "local.ovia.OVIA", label: "OVIA", isRunning: false)
        ]
        let nonPersistentRunning: [DockTileSnapshot] = [
            DockTileSnapshot(url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), bundleIdentifier: "com.apple.Terminal", label: "Terminal", isRunning: true),
            DockTileSnapshot(url: localTrialCanonicalURL, bundleIdentifier: "local.ovia.OVIA", label: "OVIA", isRunning: true)
        ]

        // 1. Running local trial via `/tmp/...` symlink must match `nonPersistentRunning[1]` (`/private/tmp/...`),
        // NOT `/Applications/OVIA.app` and NEVER overshoot into the right-hand Downloads folder (`othersCount: 1`).
        let trialCenter = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localTrialSymlinkURL,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistentRunning,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg
        )
        let installedCenter = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: installedURL,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistentRunning,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg
        )
        XCTAssertNotNil(trialCenter)
        XCTAssertNotNil(installedCenter)
        let pitch = cfg.tileSize + 2.0 // 42pt per slot, 2 slots apart (Terminal + local OVIA) = 84pt
        XCTAssertEqual((trialCenter?.x ?? 0) - (installedCenter?.x ?? 0), pitch * 2, accuracy: 0.5,
                       "Local trial OVIA must resolve 2 slots to the right of installed OVIA, never onto Downloads")

        // 2. When no URL matches, fallback prefers the RUNNING OVIA tile over an idle tile
        let unmappedURL = URL(fileURLWithPath: "/Volumes/Custom/OVIA.app")
        let fallbackCenter = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: unmappedURL,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistentRunning,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg
        )
        XCTAssertEqual(fallbackCenter?.x ?? -1, trialCenter?.x ?? -2, accuracy: 0.5)
    }

    @MainActor func testQuickPanelLiveHorizontalTrackingEdgeArrowOffsetAndZeroStaleReopen() async throws {
        let dir = TestPaths.unique("QuickLiveHorizontalTracking")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        let appIDs = Array(s.index.records.keys.prefix(5))
        XCTAssertEqual(appIDs.count, 5)
        s.state.panel.pages = [appIDs.map { Tile(id: $0) }] // 5-column wide bubble (~480pt)
        defer {
            host.dockTracker.testAnchorOverride = nil
            host.closeSurfaces()
        }

        let targetScreen = NSScreen.main ?? NSScreen.screens[0]
        let sFrame = targetScreen.frame
        let vFrame = targetScreen.visibleFrame

        var simulatedMidX: CGFloat = vFrame.midX
        var simulatedIconHeight: CGFloat = 48
        host.dockTracker.testAnchorOverride = { _, _ in
            DockAnchor(
                screenFrame: sFrame,
                visibleFrame: vFrame,
                side: .bottom,
                baseCenter: CGPoint(x: simulatedMidX, y: sFrame.minY + 8 + simulatedIconHeight * 0.5),
                currentCenter: CGPoint(x: simulatedMidX, y: sFrame.minY + 8 + simulatedIconHeight * 0.5),
                currentIconRect: CGRect(x: simulatedMidX - simulatedIconHeight * 0.5,
                                        y: sFrame.minY + 8,
                                        width: simulatedIconHeight,
                                        height: simulatedIconHeight),
                obstacleEdge: sFrame.minY + 8 + simulatedIconHeight + 12,
                dockThickness: max(vFrame.minY - sFrame.minY, 64),
                source: .accessibilityExact
            )
        }

        // 1. Open centered (`midX = vFrame.midX`, 48pt icon): bubble centers on midX, arrow at 50%
        simulatedMidX = vFrame.midX
        simulatedIconHeight = 48
        host.show(.quick)
        let baselineY = s.geometry.frame.minY
        XCTAssertEqual(s.geometry.frame.midX, simulatedMidX, accuracy: 1.0)
        XCTAssertEqual(s.geometry.frame.minX + s.geometry.tip, simulatedMidX, accuracy: 1.0)
        XCTAssertEqual(s.geometry.tip, s.geometry.frame.width * 0.5, accuracy: 1.5)

        // 2. Dismiss (parks window) -> move OVIA Dock icon LEFT & swell height to 110pt -> reopen:
        //    Horizontal position & arrow tip MUST track new left X (zero stale coordinate!), while vertical Y stays identical!
        host.dismiss()
        let leftX = vFrame.minX + 310
        simulatedMidX = leftX
        simulatedIconHeight = 110
        host.show(.quick)
        XCTAssertEqual(s.geometry.frame.minY, baselineY, accuracy: 0.001, "110pt magnification must NOT shift vertical Y")
        XCTAssertEqual(s.geometry.frame.midX, leftX, accuracy: 1.0, "Reopening from parked window must track new left midX")
        XCTAssertEqual(s.geometry.frame.minX + s.geometry.tip, leftX, accuracy: 1.0)

        // 3. Dismiss -> move OVIA Dock icon near RIGHT SCREEN EDGE (`vFrame.maxX - 68`) -> reopen:
        //    Bubble body clamps inward against screen margin, while bottom arrow tip dynamically shifts RIGHT
        //    to point directly at `rightEdgeX` (NEVER locked at 50% center!).
        host.dismiss()
        let rightEdgeX = vFrame.maxX - 68
        simulatedMidX = rightEdgeX
        simulatedIconHeight = 48
        host.show(.quick)
        XCTAssertEqual(s.geometry.frame.minY, baselineY, accuracy: 0.001)
        XCTAssertLessThanOrEqual(s.geometry.frame.maxX, vFrame.maxX - QuickPanelPositioner.screenMargin + 0.5,
                                 "Bubble right edge must clamp inside screen margin")
        XCTAssertGreaterThan(s.geometry.tip, s.geometry.frame.width * 0.72,
                             "Arrow tip must shift dynamically toward right edge, never locked at 50%")
        XCTAssertEqual(s.geometry.frame.minX + s.geometry.tip, rightEdgeX, accuracy: 1.5,
                       "Clamped bubble's arrow tip must still point directly above OVIA's right-edge Dock icon")

        // 4. Enter Expanded Organize Mode, shift OVIA icon to a new X mid-session, then finish (`endEdit(save: true)`):
        //    Both Organize bubble arrow and post-Done reopened live bubble must track the updated X with zero stale drift!
        host.closeSurfaces()
        let organizeStartX = vFrame.midX - 140
        simulatedMidX = organizeStartX
        host.organize(quick: true)
        XCTAssertEqual(s.geometry.frame.minX + s.quickEditGeometry.bubbleTip, organizeStartX, accuracy: 1.5)

        let postOrganizeX = vFrame.maxX - 75
        simulatedMidX = postOrganizeX
        // Removing 1 app triggers resizePanel -> updates horizontal tracking even near right screen clamp
        s.remove([appIDs[4]])
        XCTAssertGreaterThan(s.quickEditGeometry.bubbleTip, s.quickEditGeometry.bubbleSize.width * 0.65,
                             "Organize bubble arrow must dynamically shift right when clamped near right screen edge")
        XCTAssertEqual(s.geometry.frame.minX + s.quickEditGeometry.bubbleTip, postOrganizeX, accuracy: 1.5)

        // Clicking Done (`endEdit(save: true)`) reopens live Expanded bubble strictly at `postOrganizeX`
        // (ignoring wherever the cursor clicked the Done checkmark button!)
        host.endEdit(save: true)
        XCTAssertFalse(s.editing)
        XCTAssertEqual(s.mode, .quick)
        XCTAssertEqual(s.geometry.frame.minY, baselineY, accuracy: 0.5)
        XCTAssertEqual(s.geometry.frame.minX + s.geometry.tip, postOrganizeX, accuracy: 1.5,
                       "Reopening after Organize Done must point directly at OVIA's live Dock icon, never at the Done button")
    }

    @MainActor func testExpandedPutAllBackWidensColumnsAndClipsOverflowInsideGlassBody() async throws {
        let dir = TestPaths.unique("QuickPutAllBackOverflow")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        defer { host.closeSurfaces() }

        // Populate Expanded Organize with 90 synthetic tile IDs + enlarged icon size so overflow scroll engages
        let manyIDs = (0..<90).map { _ in UUID() }
        s.state.panel.icon = 96
        s.state.panel.pages = [Array(manyIDs.prefix(4)).map { Tile(id: $0) }]

        host.organize(quick: true)
        try await Task.sleep(for: .milliseconds(160))
        let widthAt4 = s.quickEditGeometry.bubbleSize.width

        // Put all 90 tiles into the Expanded draft
        s.change { layout in
            layout.pages = [manyIDs.map { Tile(id: $0) }]
        }
        try await Task.sleep(for: .milliseconds(220))

        let widthAt90 = s.quickEditGeometry.bubbleSize.width
        XCTAssertGreaterThan(widthAt90, widthAt4 * 1.6,
                             "Putting 90 apps into Expanded Mode must widen columns dynamically beyond 5 columns")

        let panelWin = try XCTUnwrap(host.main)
        let root = try XCTUnwrap(panelWin.contentView)
        root.layoutSubtreeIfNeeded()

        func collectViews<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
            var res: [T] = []
            if let match = view as? T { res.append(match) }
            for child in view.subviews { res.append(contentsOf: collectViews(of: type, in: child)) }
            return res
        }

        let gridInput = try XCTUnwrap(collectViews(of: GridInput.InputView.self, in: root).first)
        XCTAssertGreaterThanOrEqual(gridInput.config.metrics.columns, 8,
                                    "90 apps must expand beyond 5 columns")

        // When NSScrollView is mounted due to vertical overflow, its frame must stay strictly above
        // the bottom 10pt pointer arrow strip so scrolled icons never protrude out onto the Dock.
        if let scrollView = collectViews(of: NSScrollView.self, in: root).first {
            let scrollInInput = gridInput.convert(scrollView.bounds, from: scrollView)
            // GridInput is non-flipped (minY = bottom of bubble including 10pt arrow) or flipped (maxY = bottom):
            if gridInput.isFlipped {
                XCTAssertLessThanOrEqual(scrollInInput.maxY, gridInput.bounds.height - QuickPanelPositioner.arrowHeight - 2,
                                         "ScrollView bottom must stay inside the glass body above the bottom arrow")
            } else {
                XCTAssertGreaterThanOrEqual(scrollInInput.minY, QuickPanelPositioner.arrowHeight + 2,
                                            "ScrollView bottom must stay inside the glass body above the bottom arrow")
            }
        }
    }

    @MainActor func testFullScreenScrollWheelTurnsPagesAnywhereExceptSearchCapsule() async throws {
        let dir = TestPaths.unique("FullScreenGlobalWheel")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.state.preferences.search = true
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        defer { host.closeSurfaces() }

        let ids = Array(s.index.records.keys.prefix(9))
        XCTAssertEqual(ids.count, 9)
        var layout = Layout(name: "WheelPages", columns: 6, rows: 4)
        layout.pages = [
            [Tile(id: ids[0]), Tile(id: ids[1]), Tile(id: ids[2])],
            [Tile(id: ids[3]), Tile(id: ids[4]), Tile(id: ids[5])],
            [Tile(id: ids[6]), Tile(id: ids[7]), Tile(id: ids[8])]
        ]
        layout.pageOrigins = [.manual, .manual, .manual]
        s.state.presets = [layout]
        s.state.current = layout.id
        s.state.primary = layout.id
        s.state.initialized = true

        host.show(.full)
        try await Task.sleep(for: .milliseconds(250))
        let panel = try XCTUnwrap(host.main as? LauncherPanel)
        XCTAssertTrue(panel.routesFullScreenScrollWheel)
        panel.contentView?.layoutSubtreeIfNeeded()
        let searchRect = try XCTUnwrap(panel.searchCapsuleRectInWindow(), "Full Screen must resolve search capsule rect")
        XCTAssertEqual(s.page, 0)

        func sendWheelAtWindowPoint(_ winPt: CGPoint, dy: Int32) throws {
            let screenPt = panel.convertPoint(toScreen: winPt)
            let primaryH = NSScreen.screens.first?.frame.height ?? panel.frame.height
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
            cg.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
            cg.location = CGPoint(x: screenPt.x, y: primaryH - screenPt.y)
            let ev = try XCTUnwrap(NSEvent(cgEvent: cg))
            panel.sendEvent(ev)
        }

        // 1. Inside Search Bar capsule (center, magnifying glass left edge, right padding): NEVER turns pages!
        for x in [searchRect.midX, searchRect.minX + 12, searchRect.maxX - 12] {
            try sendWheelAtWindowPoint(CGPoint(x: x, y: searchRect.midY), dy: -3)
            XCTAssertEqual(s.page, 0, "Scroll wheel inside Search Bar capsule must NOT turn pages")
        }

        // 2. Top-left blank area outside Search Bar: turns page 0 -> 1
        try sendWheelAtWindowPoint(CGPoint(x: 40, y: panel.frame.height - 40), dy: -3)
        XCTAssertEqual(s.page, 1, "Scroll wheel in upper-left blank backdrop must turn to page 1")

        // Wait past discrete wheel cooldown (~0.35s)
        try await Task.sleep(for: .milliseconds(380))

        // 3. Lower blank area near bottom page indicator dots (well below icon grid): turns page 1 -> 2
        try sendWheelAtWindowPoint(CGPoint(x: panel.frame.width * 0.5, y: 60), dy: -3)
        XCTAssertEqual(s.page, 2, "Scroll wheel in lower blank backdrop near page dots must turn to page 2")

        try await Task.sleep(for: .milliseconds(380))

        // 4. Far right screen margin outside icon grid: opposite wheel turns page 2 -> 1
        try sendWheelAtWindowPoint(CGPoint(x: panel.frame.width - 24, y: panel.frame.height * 0.5), dy: 3)
        XCTAssertEqual(s.page, 1, "Opposite scroll wheel in right screen margin must turn back to page 1")

        // 5. Window Mode (`GlassWindow`) must ALSO turn pages anywhere outside the 48pt Search Bar capsule!
        s.page = 0
        host.show(.window)
        try await Task.sleep(for: .milliseconds(250))
        let glassWin = try XCTUnwrap(host.main as? GlassWindow)
        glassWin.contentView?.layoutSubtreeIfNeeded()
        let winSearchRect = try XCTUnwrap(glassWin.searchCapsuleRectInWindow(fullScreen: false),
                                          "Window Mode must resolve 48pt search capsule rect")
        XCTAssertEqual(winSearchRect.height, 48, accuracy: 1.0)
        XCTAssertEqual(s.page, 0)

        func sendWheelInGlassWindow(_ winPt: CGPoint, dy: Int32) throws {
            let screenPt = glassWin.convertPoint(toScreen: winPt)
            let primaryH = NSScreen.screens.first?.frame.height ?? glassWin.frame.height
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
            cg.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
            cg.location = CGPoint(x: screenPt.x, y: primaryH - screenPt.y)
            let ev = try XCTUnwrap(NSEvent(cgEvent: cg))
            glassWin.sendEvent(ev)
        }

        // Inside Window Mode Search Bar capsule: NEVER turns pages
        for x in [winSearchRect.midX, winSearchRect.minX + 10, winSearchRect.maxX - 10] {
            try sendWheelInGlassWindow(CGPoint(x: x, y: winSearchRect.midY), dy: -3)
            XCTAssertEqual(s.page, 0, "Scroll wheel inside Window Mode Search Bar capsule must NOT turn pages")
        }

        // Top-left header area (between traffic lights and search capsule): turns page 0 -> 1
        try sendWheelInGlassWindow(CGPoint(x: max(90, winSearchRect.minX - 40), y: winSearchRect.midY), dy: -3)
        XCTAssertEqual(s.page, 1, "Scroll wheel beside search bar in Window Mode must turn to page 1")

        try await Task.sleep(for: .milliseconds(360))

        // Bottom page-dots strip below grid in Window Mode: turns page 1 -> 2
        try sendWheelInGlassWindow(CGPoint(x: glassWin.frame.width * 0.5, y: 26), dy: -3)
        XCTAssertEqual(s.page, 2, "Scroll wheel in bottom page-dots area of Window Mode must turn to page 2")

        try await Task.sleep(for: .milliseconds(360))

        // Right margin outside grid in Window Mode: opposite wheel turns page 2 -> 1
        try sendWheelInGlassWindow(CGPoint(x: glassWin.frame.width - 18, y: glassWin.frame.height * 0.5), dy: 3)
        XCTAssertEqual(s.page, 1, "Opposite scroll wheel in right margin of Window Mode must turn back to page 1")
    }

    func testLiveDockMagnificationPointerGlidesLeftAndRightWhileBodyAndVerticalBaselineStayCalm() {
        let screen = CGRect(x: 0, y: 0, width: 5120, height: 2160)
        let visible = CGRect(x: 0, y: 58, width: 5120, height: 2072)
        let cfg = DockConfiguration(orientation: .bottom, tileSize: 38, magnificationEnabled: true, largeSize: 67, autoHide: false)

        let installedOVIA = URL(fileURLWithPath: "/Applications/OVIA.app").resolvingSymlinksInPath().standardizedFileURL
        let localOVIA = URL(fileURLWithPath: "/private/tmp/ovia-build7-local/OVIA.app").resolvingSymlinksInPath().standardizedFileURL

        let persistent: [DockTileSnapshot] = [
            DockTileSnapshot(url: URL(fileURLWithPath: "/Applications/Percento.app"), bundleIdentifier: "com.jakehao.mocha-dark", label: "Percento", isRunning: false),
            DockTileSnapshot(url: URL(fileURLWithPath: "/System/Applications/Notes.app"), bundleIdentifier: "com.apple.Notes", label: "Notes", isRunning: false),
            DockTileSnapshot(url: installedOVIA, bundleIdentifier: "local.ovia.OVIA", label: "OVIA", isRunning: false)
        ]
        // Include an iOS `/Wrapper/` runtime bundle sharing `com.jakehao.mocha-dark` with `Percento`
        // plus 3 genuine non-persistent running apps + local trial `OVIA` near the right Dock end.
        let nonPersistent: [DockTileSnapshot] = [
            DockTileSnapshot(url: URL(fileURLWithPath: "/private/var/folders/xx/Wrapper/Percento.app"), bundleIdentifier: "com.jakehao.mocha-dark", label: "Percento", isRunning: true),
            DockTileSnapshot(url: URL(fileURLWithPath: "/Applications/Xcode.app"), bundleIdentifier: "com.apple.dt.Xcode", label: "Xcode", isRunning: true),
            DockTileSnapshot(url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), bundleIdentifier: "com.apple.Terminal", label: "Terminal", isRunning: true),
            DockTileSnapshot(url: localOVIA, bundleIdentifier: "local.ovia.OVIA", label: "OVIA", isRunning: true)
        ]
        let nonPersistentWithoutPhantom = Array(nonPersistent.dropFirst())

        // 1. iOS `/Wrapper/` bundle must be deduplicated by bundleIdentifier so it adds ZERO phantom slot shift
        let withWrapper = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localOVIA,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistent,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg
        )
        let withoutWrapper = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localOVIA,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistentWithoutPhantom,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg
        )
        XCTAssertNotNil(withWrapper)
        XCTAssertEqual(withWrapper?.x ?? -1, withoutWrapper?.x ?? -2, accuracy: 0.01,
                       "Translocated / iOS Wrapper bundle sharing a persistent bundleIdentifier must not shift slot x")

        // 2. Hovering cursor LEFT of OVIA inside Dock band shifts OVIA's live center RIGHT (+),
        //    hovering cursor RIGHT of OVIA (on Downloads/Trash) shifts OVIA's live center LEFT (-),
        //    and hovering cursor UP inside the bubble returns exact static center!
        let restCenter = try! XCTUnwrap(withWrapper)
        let leftHover = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localOVIA,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistent,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg,
            cursorPoint: CGPoint(x: restCenter.x - 75, y: 24)
        )
        let rightHover = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localOVIA,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistent,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg,
            cursorPoint: CGPoint(x: restCenter.x + 65, y: 24)
        )
        let bubbleHover = QuickPanelPositioner.resolveSlotCenter(
            bundleURL: localOVIA,
            persistentTiles: persistent,
            nonPersistentRunningTiles: nonPersistent,
            othersCount: 1,
            screen: screen,
            visible: visible,
            configuration: cfg,
            cursorPoint: CGPoint(x: restCenter.x - 75, y: 260)
        )
        XCTAssertGreaterThan(leftHover?.x ?? 0, restCenter.x + 12,
                             "Hovering left neighbors in magnified Dock must shift OVIA center right")
        XCTAssertLessThan(rightHover?.x ?? 99999, restCenter.x - 10,
                          "Hovering Downloads/Trash to the right of OVIA must shift OVIA center left")
        XCTAssertEqual(bubbleHover?.x ?? -1, restCenter.x, accuracy: 0.01,
                       "Moving cursor above Dock into bubble must settle back to exact static slot center")

        // 3. Verify stabilized panel resolution keeps bubble body X & vertical Y completely calm
        //    while ONLY the bottom pointer arrow (`tipOffset`) glides smoothly left and right!
        let size = QuickPanelPositioner.panelSize(appCount: 8, iconSize: 64, density: 1,
                                                  fixedColumns: 0, visibleFrame: visible, side: .bottom)
        let restAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                              triggerPoint: restCenter, cursorPoint: restCenter, configuration: cfg)
        let restPlacement = QuickPanelPositioner.resolve(anchor: restAnchor, size: size)

        let leftAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                              triggerPoint: leftHover!, cursorPoint: leftHover!, configuration: cfg)
        let leftPlacement = QuickPanelPositioner.resolve(anchor: leftAnchor, size: size,
                                                         stabilizedAxisOrigin: restPlacement.frame.minX)

        let rightAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                               triggerPoint: rightHover!, cursorPoint: rightHover!, configuration: cfg)
        let rightPlacement = QuickPanelPositioner.resolve(anchor: rightAnchor, size: size,
                                                          stabilizedAxisOrigin: restPlacement.frame.minX)

        // Vertical Y and stabilized horizontal body X remain 100% still (`0.0pt` wobble), while `tipOffset` glides!
        XCTAssertEqual(leftPlacement.frame.minY, restPlacement.frame.minY, accuracy: 0.001)
        XCTAssertEqual(rightPlacement.frame.minY, restPlacement.frame.minY, accuracy: 0.001)
        XCTAssertEqual(leftPlacement.frame.minX, restPlacement.frame.minX, accuracy: 0.001)
        XCTAssertEqual(rightPlacement.frame.minX, restPlacement.frame.minX, accuracy: 0.001)
        XCTAssertGreaterThan(leftPlacement.tipOffset, restPlacement.tipOffset + 10,
                             "Bottom pointer arrow must glide right when left Dock icons magnify")
        XCTAssertLessThan(rightPlacement.tipOffset, restPlacement.tipOffset - 10,
                          "Bottom pointer arrow must glide left when Downloads/Trash magnify")
    }

    @MainActor func testOrganizeTrailingBlankPageWheelTurningFinishedWindowHeaderAndToolbarInLibrary() async throws {
        // 1. Verify `.putAllBack` and `.returnAll` are distinct non-empty vector glyphs
        let putPath = OVIAIcon(.putAllBack, size: 22).scaledPath
        let retPath = OVIAIcon(.returnAll, size: 22).scaledPath
        XCTAssertFalse(putPath.isEmpty)
        XCTAssertFalse(retPath.isEmpty)
        XCTAssertNotEqual(putPath.description, retPath.description)

        let dir = TestPaths.unique("OrganizeTrailingBlankAndToolbar")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.state.preferences.search = true
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        defer { host.closeSurfaces() }

        let ids = Array(s.index.records.keys.sorted { $0.uuidString < $1.uuidString }.prefix(6))
        XCTAssertEqual(ids.count, 6)

        // Seed 1 app on Page 0 (just like MacCleaner Pro in real usage)
        var seed = Layout(name: "SingleItem", columns: 6, rows: 4)
        seed.pages = [[Tile(id: ids[0])]]
        seed.pageOrigins = [.manual]
        s.state.presets = [seed]
        s.state.current = seed.id
        s.state.primary = seed.id
        s.state.initialized = true

        host.organize(quick: false, empty: false)
        try await Task.sleep(for: .milliseconds(250))

        // 2. Left Organize window directly renders the finished Window Mode header (with 48pt Search Bar!),
        //    and right Unorganized window holds the 7-icon toolbar capsule with width >= 480pt.
        let mainGlass = try XCTUnwrap(host.main as? GlassWindow)
        let libGlass = try XCTUnwrap(host.library as? GlassWindow)
        mainGlass.contentView?.layoutSubtreeIfNeeded()
        libGlass.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNotNil(mainGlass.searchCapsuleRectInWindow(fullScreen: false),
                        "Main Organize window must use the finished Window Mode header with Search Bar")
        XCTAssertGreaterThanOrEqual(libGlass.frame.width, 480)
        XCTAssertGreaterThanOrEqual(libGlass.minSize.width, 480)

        func sendWheel(_ dy: Int32) throws {
            let screenPt = mainGlass.convertPoint(toScreen: CGPoint(x: mainGlass.frame.width * 0.5, y: 28))
            let primaryH = NSScreen.screens.first?.frame.height ?? mainGlass.frame.height
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0))
            cg.timestamp = UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
            cg.location = CGPoint(x: screenPt.x, y: primaryH - screenPt.y)
            mainGlass.sendEvent(try XCTUnwrap(NSEvent(cgEvent: cg)))
        }

        // 3. Even with only 1 app on Page 0, scrolling down with the mouse wheel turns onto trailing blank Page 1!
        XCTAssertEqual(s.page, 0)
        try sendWheel(-3)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(s.page, 1, "Organize Mode must always expose 1 trailing blank page reachable via mouse wheel")

        // Further scrolling down on the 1 trailing blank page stops at 1 (never creates multiple blank pages)
        try await Task.sleep(for: .milliseconds(360))
        try sendWheel(-3)
        XCTAssertEqual(s.page, 1)

        // 4. Adding `ids[1]` while standing on blank Page 1 places it onto Page 1 AND immediately exposes blank Page 2!
        s.add([ids[1]])
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(s.layout.pages.map { $0.map(\.id) }, [[ids[0]], [ids[1]]])
        XCTAssertEqual(s.page, 1)

        try await Task.sleep(for: .milliseconds(360))
        try sendWheel(-3)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(s.page, 2, "Populating Page 1 must immediately expose trailing blank Page 2")

        // 5. Removing `ids[0]` from Page 0 during Organize Mode keeps Page 0 blank mid-edit (`[[], [ids[1]]]`),
        //    and clicking Done (`endEdit(save: true)`) strips ALL blank pages (both Page 0 and trailing Page 2)!
        s.remove([ids[0]])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(s.layout.pages.map(\.count), [0, 1],
                       "Emptied intermediate page must remain blank until Organize finishes")

        host.endEdit(save: true)
        XCTAssertFalse(s.editing)
        XCTAssertEqual(s.state.active.pages.map { $0.map(\.id) }, [[ids[1]]],
                       "Finishing Organize must strip all blank pages and NOT force-append unplaced apps")
    }

    @MainActor func testLibraryWindowMinWidthClamp480Quick340AndToolbarCapsuleWidths() async throws {
        let dir = TestPaths.unique("LibraryClampAndCapsules")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        s.state.preferences.roots = [URL(fileURLWithPath: "/System/Applications")]
        s.state.preferences.animate = false
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(s.index.ready)
        defer {
            host.closeSurfaces()
            s.index.stop()
        }

        let screen = Windows.display
        let visible = screen.visibleFrame
        let expectedDefaultLibW = min(500, max(480, visible.width * 0.32))

        // 1. Default restored("library") width must follow min(500, max(480, v.width * 0.32)).
        let defaultFrame = host.restored("library", screen: screen)
        XCTAssertEqual(defaultFrame.width, min(visible.width, expectedDefaultLibW), accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(defaultFrame.width, min(visible.width, 480))

        // 2. Persisted narrow frames (< 480pt) in either generic or per-screen key must clamp up to 480pt.
        let narrowSaved = CGRect(x: visible.midX - 210, y: visible.midY - 220, width: 420, height: 500)
        s.state.frames["library"] = narrowSaved
        let clampedGeneric = host.restored("library", screen: screen)
        XCTAssertEqual(clampedGeneric.width, min(visible.width, 480), accuracy: 0.5)

        s.state.frames.removeValue(forKey: "library")
        s.state.frames[host.frameKey("library", screen)] = CGRect(x: visible.minX + 40, y: visible.minY + 40, width: 452, height: 500)
        let clampedPerScreen = host.restored("library", screen: screen)
        XCTAssertEqual(clampedPerScreen.width, min(visible.width, 480), accuracy: 0.5)

        // 3. Dual-window organize enforces minSize.width == 480 and frame.width >= 480.
        host.organize(quick: false, empty: false)
        try await Task.sleep(for: .milliseconds(150))
        let dualLib = try XCTUnwrap(host.library)
        XCTAssertEqual(dualLib.minSize.width, 480, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(dualLib.frame.width, min(visible.width, 480))

        // 4. Measure exact SwiftUI capsule widths for all 3 organizer toolbar configurations.
        let dualCapsuleHost = NSHostingController(
            rootView: OrganizerToolbarCapsule(s: s, includeLibraryActions: true, includeSavePreset: true)
        )
        let dualCapsuleSize = dualCapsuleHost.sizeThatFits(in: CGSize(width: 400, height: 60))
        XCTAssertEqual(dualCapsuleSize.width, 242, accuracy: 0.5, "7-icon dual-window toolbar capsule must be exactly 242pt")
        XCTAssertEqual(dualCapsuleSize.height, 34, accuracy: 0.5)

        let quickBubbleCapsuleHost = NSHostingController(
            rootView: OrganizerToolbarCapsule(s: s, includeLibraryActions: false, includeSavePreset: false)
        )
        let quickBubbleCapsuleSize = quickBubbleCapsuleHost.sizeThatFits(in: CGSize(width: 400, height: 60))
        XCTAssertEqual(quickBubbleCapsuleSize.width, 141, accuracy: 0.5, "4-icon expanded bubble capsule must be 141pt without stray dividers")
        XCTAssertEqual(quickBubbleCapsuleSize.height, 34, accuracy: 0.5)

        let quickLibraryCapsuleHost = NSHostingController(
            rootView: LibraryActionsToolbarCapsule(s: s)
        )
        let quickLibraryCapsuleSize = quickLibraryCapsuleHost.sizeThatFits(in: CGSize(width: 400, height: 60))
        XCTAssertEqual(quickLibraryCapsuleSize.width, 72, accuracy: 0.5, "2-icon expanded right-window capsule must be exactly 72pt")
        XCTAssertEqual(quickLibraryCapsuleSize.height, 34, accuracy: 0.5)

        // Verify horizontal pixel budgets at minimum window widths.
        XCTAssertGreaterThanOrEqual(480 - 88 - 8 - dualCapsuleSize.width - 16, 120)
        XCTAssertGreaterThanOrEqual(340 - 88 - 8 - quickLibraryCapsuleSize.width - 16, 120)

        // 5. Expanded organize preserves 340pt minimum width on the right-hand library window.
        host.endEdit(save: false)
        host.organize(quick: true, empty: false)
        try await Task.sleep(for: .milliseconds(150))
        let quickLib = try XCTUnwrap(host.library)
        XCTAssertEqual(quickLib.minSize.width, 340, accuracy: 0.5)
    }

    @MainActor func testToolbarCapsulesZeroWidthJitterAcrossRefreshStatesAndSearchBarNetWidth() throws {
        let dir = TestPaths.unique("CapsuleStatesAndSearchWidth")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        defer { s.index.stop() }

        // 1. Verify 7-icon (242pt) and 2-icon (72pt) capsules maintain exact width & height
        //    across idle, active scanning spinner, and 2-second accent highlight states.
        let states: [(name: String, refreshing: Bool, justRefreshed: Bool)] = [
            ("idle", false, false),
            ("refreshing", true, false),
            ("highlighted", false, true)
        ]
        for state in states {
            s.isRefreshingApps = state.refreshing
            s.didJustRefreshApps = state.justRefreshed

            let dualHost = NSHostingController(
                rootView: OrganizerToolbarCapsule(s: s, includeLibraryActions: true, includeSavePreset: true)
            )
            let dualSize = dualHost.sizeThatFits(in: CGSize(width: 400, height: 60))
            XCTAssertEqual(dualSize.width, 242, accuracy: 0.5, "7-icon capsule width jittered in \(state.name) state")
            XCTAssertEqual(dualSize.height, 34, accuracy: 0.5, "7-icon capsule height jittered in \(state.name) state")

            let quickHost = NSHostingController(rootView: LibraryActionsToolbarCapsule(s: s))
            let quickSize = quickHost.sizeThatFits(in: CGSize(width: 400, height: 60))
            XCTAssertEqual(quickSize.width, 72, accuracy: 0.5, "2-icon capsule width jittered in \(state.name) state")
            XCTAssertEqual(quickSize.height, 34, accuracy: 0.5, "2-icon capsule height jittered in \(state.name) state")
        }
        s.isRefreshingApps = false
        s.didJustRefreshApps = false

        // 2. Mount real LibraryView inside NSHostingView at exact minimum widths (480pt dual / 340pt expanded)
        //    and verify actual laid-out search capsule net width >= 120pt with zero overlap.
        func findTextFields(in view: NSView) -> [NSTextField] {
            var out: [NSTextField] = []
            if let tf = view as? NSTextField, tf.isEditable { out.append(tf) }
            for sub in view.subviews { out.append(contentsOf: findTextFields(in: sub)) }
            return out
        }

        func findButtons(in view: NSView) -> [NSButton] {
            var out: [NSButton] = []
            if let btn = view as? NSButton { out.append(btn) }
            for sub in view.subviews { out.append(contentsOf: findButtons(in: sub)) }
            return out
        }

        let cases: [(width: CGFloat, quick: Bool, expectedCapsuleNet: CGFloat)] = [
            (480, false, 126),
            (340, true, 156)
        ]
        for testCase in cases {
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: testCase.width, height: 480),
                               styleMask: [.titled, .closable, .resizable],
                               backing: .buffered,
                               defer: false)
            win.isReleasedWhenClosed = false
            defer {
                win.contentView = nil
                win.close()
            }
            var query = ""
            let view = LibraryView(
                index: s.index,
                query: Binding(get: { query }, set: { query = $0 }),
                layout: s.layout,
                aliases: [:],
                add: { _ in },
                remove: { _ in },
                files: { _ in },
                unhide: { _ in },
                motion: false,
                quickOrganize: testCase.quick,
                organizerSession: s
            )
            let hosting = NSHostingView(rootView: view)
            hosting.frame = win.contentView!.bounds
            win.contentView = hosting
            win.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12))
            hosting.layoutSubtreeIfNeeded()

            let fields = findTextFields(in: hosting)
            let searchField = try XCTUnwrap(fields.first, "Expected search NSTextField at width \(testCase.width)")
            let fieldRect = searchField.convert(searchField.bounds, to: hosting)
            XCTAssertGreaterThan(fieldRect.width, 60, "Search text field squeezed too narrow at \(testCase.width)pt")

            let buttons = findButtons(in: hosting)
                .map { $0.convert($0.bounds, to: hosting) }
                .filter { $0.width >= 20 && $0.minX > fieldRect.maxX }
            if let leftmostButtonMinX = buttons.map(\.minX).min() {
                // Toolbar capsule starts 6pt left of its first 28pt button, separated by 8pt from search capsule (which starts at x=88).
                let measuredSearchCapsuleWidth = (leftmostButtonMinX - 6 - 8) - 88
                XCTAssertGreaterThanOrEqual(measuredSearchCapsuleWidth, 120,
                                            "Laid-out search capsule width must be >= 120pt at \(testCase.width)pt")
                XCTAssertEqual(measuredSearchCapsuleWidth, testCase.expectedCapsuleNet, accuracy: 2.0)
                XCTAssertLessThan(fieldRect.maxX, leftmostButtonMinX - 6, "Search field must never overlap toolbar capsule")
            } else {
                // Fallback geometric assertion using search field bounds (+10pt leading padding +16pt icon +6pt spacing +10pt trailing padding = 42pt)
                let inferredCapsuleWidth = fieldRect.width + 42
                XCTAssertGreaterThanOrEqual(inferredCapsuleWidth, 120,
                                            "Search capsule width must be >= 120pt at \(testCase.width)pt")
                XCTAssertEqual(inferredCapsuleWidth, testCase.expectedCapsuleNet, accuracy: 4.0)
            }
        }
    }

    @MainActor func testGlassWindowReduceTransparencyTogglePreservesContentHostFrame() throws {
        let dir = TestPaths.unique("GlassReduceTransparencyToggle")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host
        defer { s.index.stop() }

        let window = GlassWindow(contentRect: CGRect(x: 160, y: 160, width: 480, height: 624),
                                 title: tr("Unorganized"))
        defer {
            window.installContent(nil)
            window.close()
        }
        let hosted = NSHostingView(rootView: LibraryWindow(s: s))
        hosted.sizingOptions = []
        window.installContent(hosted)
        let shell = window.glassContainer

        func assertHostedFillsShell(_ phase: String, expectReduced: Bool) {
            shell.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(shell.bounds.width, 0, "\(phase): shell bounds width must be > 0")
            XCTAssertGreaterThan(shell.bounds.height, 0, "\(phase): shell bounds height must be > 0")
            XCTAssertEqual(shell.contentHostView.frame, shell.bounds,
                           "\(phase): contentHost must fill shell.bounds without collapsing to 0x0")
            XCTAssertEqual(hosted.frame, shell.contentHostView.bounds,
                           "\(phase): hosted NSHostingView must fill contentHost.bounds")
            if expectReduced {
                XCTAssertTrue(shell.contentHostView.translatesAutoresizingMaskIntoConstraints,
                              "\(phase): contentHost must restore translatesAutoresizingMaskIntoConstraints = true inside fallbackView")
            }
        }

        // Transparent -> Reduced Transparency -> Resize while Reduced -> Transparent -> Reduced again
        shell.applyTransparencyMode(reduced: false)
        assertHostedFillsShell("initial-transparent", expectReduced: false)

        shell.applyTransparencyMode(reduced: true)
        assertHostedFillsShell("toggled-reduced-1", expectReduced: true)

        window.setFrame(CGRect(x: 160, y: 160, width: 520, height: 660), display: true)
        assertHostedFillsShell("resized-while-reduced", expectReduced: true)

        shell.applyTransparencyMode(reduced: false)
        assertHostedFillsShell("toggled-back-transparent", expectReduced: false)

        shell.applyTransparencyMode(reduced: true)
        assertHostedFillsShell("toggled-reduced-2", expectReduced: true)

        // Reinstalling hosted content while already in Reduced Transparency must also fill bounds immediately.
        let reinstalled = NSHostingView(rootView: LibraryWindow(s: s))
        reinstalled.sizingOptions = []
        window.installContent(reinstalled)
        shell.layoutSubtreeIfNeeded()
        XCTAssertEqual(shell.contentHostView.frame, shell.bounds)
        XCTAssertEqual(reinstalled.frame, shell.contentHostView.bounds)
        XCTAssertTrue(shell.contentHostView.translatesAutoresizingMaskIntoConstraints)
    }
}
