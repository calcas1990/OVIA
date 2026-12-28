import XCTest
@testable import OVIA

final class InteractionRegressionTests: XCTestCase {
    func testOneTurnPerEdgeVisit() {
        // Upgraded contract: two-stage continuous multi-page turning while holding in an edge hotzone.
        var hover = GridHover()
        // 1. No premature turn before initial delay (~0.46s)
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 0.00))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 0.25))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 0.45))
        // 2. First page turn fires at initial delay
        XCTAssertTrue(hover.dwell(.edge(1), canTurnEdge: true, now: 0.46))
        // 3. Holding inside the same edge hotzone continues turning every ~0.70s (page 2 -> 3 -> 4)
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 0.90))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 1.15))
        XCTAssertTrue(hover.dwell(.edge(1), canTurnEdge: true, now: 1.16))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 1.85))
        XCTAssertTrue(hover.dwell(.edge(1), canTurnEdge: true, now: 1.86))
        XCTAssertTrue(hover.dwell(.edge(1), canTurnEdge: true, now: 2.56))
        // 4. Automatically stops at first/last/trailing-blank page boundary
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: false, now: 3.30))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: false, now: 4.10))
        // 5. Leaving the edge hotzone immediately resets the continuous timer
        XCTAssertFalse(hover.dwell(.before(2), canTurnEdge: true, now: 4.20))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 4.30))
        XCTAssertFalse(hover.dwell(.edge(1), canTurnEdge: true, now: 4.74))
        XCTAssertTrue(hover.dwell(.edge(1), canTurnEdge: true, now: 4.76))
        // 6. Explicit reset (drop / cancel / wheel turn) restarts from initial delay
        hover.reset()
        XCTAssertFalse(hover.dwell(.edge(-1), canTurnEdge: true, now: 5.00))
        XCTAssertFalse(hover.dwell(.edge(-1), canTurnEdge: true, now: 5.44))
        XCTAssertTrue(hover.dwell(.edge(-1), canTurnEdge: true, now: 5.46))
    }

    func testSmallWheelTicksAccumulateAndIdleBurstsExpire() {
        var swipe = GridSwipe()
        XCTAssertEqual(swipe.wheel(1, now: 1), 0)
        XCTAssertEqual(swipe.wheel(1, now: 2), 0)
        XCTAssertEqual(swipe.wheel(1, now: 2.08), -1)
        XCTAssertEqual(swipe.wheel(3, now: 2.12), 0)
    }

    func testPageResistanceAtBothEndsAndSinglePage() {
        let width: CGFloat = 640
        let pull = GridSwipe.displayOffset(100, page: 0, count: 3, width: width)
        XCTAssertGreaterThan(pull, 0)
        XCTAssertLessThan(pull, 100)
        XCTAssertEqual(GridSwipe.displayOffset(-100, page: 2, count: 3, width: width), -pull)
        XCTAssertEqual(GridSwipe.displayOffset(-100, page: 0, count: 1, width: width), -pull)
        XCTAssertEqual(GridSwipe.displayOffset(100, page: 0, count: 1, width: width), pull)
        XCTAssertEqual(GridSwipe.displayOffset(0, page: 0, count: 1, width: width), 0)
        XCTAssertEqual(GridSwipe.displayOffset(100, page: 1, count: 3, width: width), 100)
        XCTAssertLessThan(GridSwipe.displayOffset(200, page: 0, count: 1, width: width), 2 * pull)
    }

    func testReleaseVelocityCanCancelAnOtherwiseLongTurn() {
        var swipe = GridSwipe()
        swipe.track(-210, now: 1)
        swipe.track(50, now: 1.02)
        XCTAssertEqual(swipe.finish(width: 600, now: 1.03), 0)
    }

    func testFolderCyclesKeepStableIdentityAndOrder() {
        let a = UUID(), b = UUID(), c = UUID()
        var layout = Layout(pages: [[Tile(id: a), Tile(id: b), Tile(id: c)]])
        for _ in 0..<100 {
            let folder = UUID()
            layout.move([b], to: .group(a, "Pair"), folderID: folder)
            XCTAssertEqual(layout.pages.first?.first?.id, folder)
            layout.move([b], to: .before(c))
            XCTAssertEqual(layout.pages.first?.map(\.id), [a, b, c])
            XCTAssertTrue(layout.valid())
        }
    }
}
