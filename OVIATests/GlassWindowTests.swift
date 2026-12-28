import XCTest
import AppKit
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
            for (x,y) in [(10.0,h/2),(w-10,h/2),(w/2,10),(w/2,h-10),(22,22),(w-22,22),(22,h-22),(w-22,h-22)] {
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
}
