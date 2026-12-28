import XCTest
@testable import OVIA

final class InteractionRegressionTests: XCTestCase {
    func testOneTurnPerEdgeVisit() {
        var hover = GridHover()
        XCTAssertFalse(hover.dwell(.edge(-1), now: 0))
        XCTAssertTrue(hover.dwell(.edge(-1), now: 0.5))
        XCTAssertFalse(hover.dwell(.edge(-1), now: 1.5))
        hover.reset()
        XCTAssertFalse(hover.dwell(.edge(-1), now: 2))
        XCTAssertTrue(hover.dwell(.edge(-1), now: 2.5))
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
