import XCTest
import AppKit
import ScreenCaptureKit
@testable import OVIA

final class GlassWindowTests: XCTestCase {
    @MainActor func testResizeBandsAndControls() throws {
        let window = GlassWindow(contentRect: CGRect(x: 120, y: 120, width: 960, height: 680), title: "OVIA")
        defer { window.close() }
        let shell = window.glassContainer
        XCTAssertEqual(shell.layer?.masksToBounds, true)
        XCTAssertEqual(shell.layer?.cornerCurve, .continuous)
        XCTAssertEqual(shell.layer?.cornerRadius, window.cornerRadius)
        let edge = try XCTUnwrap(shell.subviews.compactMap { $0 as? WindowResizeEdgeView }.first)
        for size in [CGSize(width: 640, height: 500), CGSize(width: 960, height: 680), CGSize(width: 1240, height: 820)] {
            window.setFrame(CGRect(origin: window.frame.origin, size: size), display: true)
            shell.layoutSubtreeIfNeeded()
            let w = size.width, h = size.height
            for (x,y) in [(10.0,h/2),(w-10,h/2),(w/2,10),(w/2,h-10),(22,22),(w-22,22),(22,h-22),(w-22,h-22),(32,32),(w-32,32),(w-32,h-32)] {
                XCTAssertTrue(shell.hitTest(CGPoint(x:x,y:y)) === edge, "Miss at \(x),\(y)")
            }
            for (dx,dy) in [(-1,0),(1,0),(0,-1),(0,1),(-1,-1),(1,-1),(-1,1),(1,1)] {
                let x = dx < 0 ? 16 : dx > 0 ? w-16 : w/2
                let y = dy < 0 ? 16 : dy > 0 ? h-16 : h/2
                let grab = CGPoint(x: dy == 0 ? (dx < 0 ? 9 : w-9) : x, y: dx == 0 ? (dy < 0 ? 9 : h-9) : y)
                for _ in 0..<10 {
                    let before = window.frame
                    let start = window.convertPoint(toScreen: grab)
                    let end = CGPoint(x: start.x + CGFloat(dx*8), y: start.y + CGFloat(dy*8))
                    func mouse(_ type: NSEvent.EventType, _ screen: CGPoint) throws -> NSEvent {
                        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: screen),
                            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: 0.5))
                    }
                    let hit = try XCTUnwrap(shell.hitTest(grab) as? WindowResizeEdgeView)
                    hit.mouseDown(with: try mouse(.leftMouseDown, start))
                    hit.mouseDragged(with: try mouse(.leftMouseDragged, end))
                    hit.mouseUp(with: try mouse(.leftMouseUp, end))
                    XCTAssertEqual(window.frame.width, w + CGFloat(abs(dx)*8))
                    XCTAssertEqual(window.frame.height, h + CGFloat(abs(dy)*8))
                    XCTAssertEqual(window.frame.minX, before.minX + CGFloat(min(0,dx)*8))
                    XCTAssertEqual(window.frame.minY, before.minY + CGFloat(min(0,dy)*8))
                    window.setFrame(before, display: true)
                }
            }
            XCTAssertNil(edge.hitTest(CGPoint(x: 30,y:h-35)))
            XCTAssertNil(edge.hitTest(CGPoint(x:w/2,y:h/2)))
        }
    }

    @MainActor func testNativeGlassMaterialsAndMotionTransitions() {
        let window = GlassWindow(contentRect: CGRect(x: 120, y: 120, width: 960, height: 680), title: "OVIA")
        defer { window.close() }
        let shell = window.glassContainer

        // Adaptive / Light / Standard / Strong / Custom all use native .regular Liquid Glass
        window.updateGlassAppearance(material: 0, tintOpacity: 0.25)
        XCTAssertEqual(shell.activeGlassStyle, .regular)
        XCTAssertEqual(shell.activeGlassTintAlpha, 0, accuracy: 0.001)

        window.updateGlassAppearance(material: 1, tintOpacity: 0.25)
        XCTAssertEqual(shell.activeGlassStyle, .clear)
        XCTAssertEqual(shell.activeGlassTintAlpha, 0, accuracy: 0.001)

        for mat in [2, 3] {
            window.updateGlassAppearance(material: mat, tintOpacity: 0.25)
            XCTAssertEqual(shell.activeGlassStyle, .regular)
        }

        window.updateGlassAppearance(material: 4, tintOpacity: 0.25)
        XCTAssertEqual(shell.activeGlassStyle, .regular)
        XCTAssertGreaterThan(shell.activeGlassTintAlpha, 0.25)

        window.updateGlassAppearance(material: 5, tintOpacity: 0.0)
        XCTAssertEqual(shell.activeGlassStyle, .regular)
        XCTAssertEqual(shell.activeGlassTintAlpha, 0, accuracy: 0.001)

        window.updateGlassAppearance(material: 5, tintOpacity: 0.6)
        XCTAssertEqual(shell.activeGlassStyle, .regular)
        XCTAssertEqual(shell.activeGlassTintAlpha, 0.6, accuracy: 0.001)

        // Reduce-motion transitions stay at identity transform and keep continuous rounded clipping
        window.prepareForPresent(motion: false)
        XCTAssertTrue(CATransform3DIsIdentity(shell.layer?.transform ?? CATransform3DIdentity))
        let exp = expectation(description: "present")
        window.animatePresent(motion: false) { exp.fulfill() }
        wait(for: [exp], timeout: 2.0)
        XCTAssertTrue(CATransform3DIsIdentity(shell.layer?.transform ?? CATransform3DIdentity))
        XCTAssertEqual(shell.layer?.masksToBounds, true)
        XCTAssertEqual(shell.layer?.cornerCurve, .continuous)

        // Interactive dismiss progress transforms smoothly and cancels back to identity
        window.applyInteractiveDismissProgress(0.5)
        XCTAssertFalse(CATransform3DIsIdentity(shell.layer?.transform ?? CATransform3DIdentity))
        XCTAssertLessThan(window.alphaValue, 1.0)
        window.cancelInteractiveDismiss(motion: false)
        XCTAssertTrue(CATransform3DIsIdentity(shell.layer?.transform ?? CATransform3DIdentity))
        XCTAssertEqual(window.alphaValue, 1.0, accuracy: 0.001)

        // Rapid dismiss interrupted by present must never leave stale transform from older dismiss completion
        let dismissExp = expectation(description: "rapid-dismiss")
        let presentExp = expectation(description: "rapid-present")
        window.animateDismiss(motion: true) { dismissExp.fulfill() }
        window.prepareForPresent(motion: true)
        window.animatePresent(motion: true) { presentExp.fulfill() }
        wait(for: [dismissExp, presentExp], timeout: 2.0)
        XCTAssertTrue(CATransform3DIsIdentity(shell.layer?.transform ?? CATransform3DIdentity))
        XCTAssertEqual(window.alphaValue, 1.0, accuracy: 0.01)
    }

    @MainActor func testOutsideClickDismissMatrixAndMonitorCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OVIA-Outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let s = Session(directory: dir)
        host.s = s
        s.host = host

        s.mode = .full
        s.state.preferences.pinned = true
        s.state.preferences.outside = false
        XCTAssertTrue(host.shouldDismissOnOutsideClick)

        s.mode = .window
        s.state.preferences.pinned = false
        s.state.preferences.outside = true
        XCTAssertTrue(host.shouldDismissOnOutsideClick)
        s.state.preferences.pinned = true
        XCTAssertFalse(host.shouldDismissOnOutsideClick)
        s.state.preferences.pinned = false
        s.state.preferences.outside = false
        XCTAssertFalse(host.shouldDismissOnOutsideClick)

        s.mode = .quick
        s.state.preferences.quickOutside = true
        XCTAssertTrue(host.shouldDismissOnOutsideClick)
        s.state.preferences.quickOutside = false
        XCTAssertFalse(host.shouldDismissOnOutsideClick)

        host.closeSurfaces()
        XCTAssertNil(host.outsideClickMonitor)
    }

    @MainActor func testDarkModeEliminatesOuterBlackRimAndDragYieldsResizeEdges() async throws {
        let prevApp = NSApp.appearance
        defer { NSApp.appearance = prevApp }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("OVIA-DarkRim-\(UUID().uuidString)")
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
        s.state.preferences.appearance = 2 // Dark Mode
        s.state.preferences.pinned = true
        s.start()
        for _ in 0..<100 where !s.index.ready { try await Task.sleep(for: .milliseconds(50)) }
        defer { host.closeSurfaces() }

        host.configure()
        host.organize(quick: false)
        try await Task.sleep(for: .milliseconds(350))

        let mainWin = try XCTUnwrap(host.main as? GlassWindow)
        let libWin = try XCTUnwrap(host.library as? GlassWindow)

        // Outer NSWindow stays .aqua so WindowServer omits the 1px Dark Mode black stroke,
        // while glassContainer and all hosted views render true .darkAqua.
        XCTAssertEqual(mainWin.appearance?.name, .aqua)
        XCTAssertEqual(libWin.appearance?.name, .aqua)
        XCTAssertEqual(mainWin.glassContainer.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]), .darkAqua)
        XCTAssertEqual(libWin.glassContainer.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]), .darkAqua)

        // Verify real WindowServer capture over pure white background has smooth shadow falloff
        // with zero sharp 1px black rim spike outside the glass specular edge.
        let content = try await SCShareableContent.currentProcess
        for win in [mainWin, libWin] {
            let scWin = try XCTUnwrap(content.windows.first { $0.windowID == CGWindowID(win.windowNumber) })
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            let scale = (win.screen ?? NSScreen.screens[0]).backingScaleFactor
            let cfg = SCStreamConfiguration()
            cfg.ignoreShadowsSingleWindow = false
            cfg.width = max(1, Int((filter.contentRect.width * scale).rounded()))
            cfg.height = max(1, Int((filter.contentRect.height * scale).rounded()))
            cfg.showsCursor = false
            let rawCG = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let rep = NSBitmapImageRep(cgImage: rawCG)
            let midY = rep.pixelsHigh / 2
            var firstGlassX = 0
            for x in 0..<(rep.pixelsWide / 2) {
                let a = rep.colorAt(x: x, y: midY)?.alphaComponent ?? 0
                if a > 0.45 { firstGlassX = x; break }
            }
            XCTAssertGreaterThan(firstGlassX, 4)
            // Pixel immediately outside the glass edge must NOT be a high-alpha pure-black rim (old bug had RGB<=15, alpha>=0.43).
            if let outer = rep.colorAt(x: firstGlassX - 1, y: midY)?.usingColorSpace(.sRGB) {
                let isHardBlackRim = outer.redComponent < 0.08 && outer.alphaComponent > 0.40
                XCTAssertFalse(isHardBlackRim, "Detected 1px black rim outside dark GlassWindow: r=\(outer.redComponent) a=\(outer.alphaComponent)")
            }
        }

        // While dragging any icon/folder, WindowResizeEdgeView must yield hit-testing so window-edge cross-page drags never stall.
        let shell = mainWin.glassContainer
        let edge = try XCTUnwrap(shell.subviews.compactMap { $0 as? WindowResizeEdgeView }.first)
        XCTAssertTrue(shell.hitTest(CGPoint(x: 8, y: shell.bounds.midY)) === edge)
        InternalDragBridge.shared.isLocalDragging = true
        XCTAssertFalse(shell.hitTest(CGPoint(x: 8, y: shell.bounds.midY)) === edge)
        XCTAssertNil(edge.hitTest(CGPoint(x: 8, y: shell.bounds.midY)))
        XCTAssertNil(edge.hitTest(CGPoint(x: shell.bounds.width - 8, y: shell.bounds.midY)))
        InternalDragBridge.shared.isLocalDragging = false
        XCTAssertTrue(shell.hitTest(CGPoint(x: 8, y: shell.bounds.midY)) === edge)

        // Switching to Light Mode updates content appearance cleanly too.
        s.state.preferences.appearance = 1
        host.configure()
        XCTAssertEqual(mainWin.glassContainer.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]), .aqua)
        XCTAssertEqual(libWin.glassContainer.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]), .aqua)
    }
}
