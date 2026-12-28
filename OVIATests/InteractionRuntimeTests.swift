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
}
