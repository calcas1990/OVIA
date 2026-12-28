import XCTest
@testable import OVIA

final class GridTests: XCTestCase {
    func testFixedGrid6x4AcrossResizeRange() {
        let layout = Layout() // default 6 x 4
        XCTAssertEqual(layout.columns, 6)
        XCTAssertEqual(layout.rows, 4)
        let minSize = GridMetrics.minimumWindowSize(columns: 6, rows: 4, showNames: true, fontSize: 13)
        for width in stride(from: Int(minSize.width), through: 3200, by: 40) {
            let insets = GridInsets.window(for: CGSize(width: width, height: 780))
            let availW = max(1, CGFloat(width) - insets.horizontal * 2)
            let availH = max(1, 780 - insets.headerHeight - insets.topGap - insets.bottomGap - insets.dotsBottom - 24)
            let m = GridMetrics(size: CGSize(width: availW, height: availH), layout: layout, caption: 25)
            // Fixed columns & rows NEVER grow or shrink during window resize.
            XCTAssertEqual(m.columns, 6)
            XCTAssertEqual(m.rows, 4)
            XCTAssertGreaterThanOrEqual(m.icon, 40)
            XCTAssertLessThanOrEqual(m.icon, 96)
            XCTAssertLessThanOrEqual(m.width * CGFloat(m.columns), availW + 0.5)
            XCTAssertLessThanOrEqual(m.height * CGFloat(m.rows), availH + 0.5)
            XCTAssertGreaterThanOrEqual(insets.horizontal, 48)
        }
    }

    func testMinimumWindowSizePreventsClipping() {
        let minSize = GridMetrics.minimumWindowSize(columns: 6, rows: 4, showNames: true, fontSize: 13)
        XCTAssertGreaterThanOrEqual(minSize.width, 560)
        XCTAssertGreaterThanOrEqual(minSize.height, 460)
        let insets = GridInsets.window(for: minSize)
        let availW = minSize.width - insets.horizontal * 2
        let availH = minSize.height - insets.headerHeight - insets.topGap - insets.bottomGap - insets.dotsBottom - 22
        let m = GridMetrics(size: CGSize(width: availW, height: availH), layout: Layout(), caption: 25)
        XCTAssertEqual(m.columns, 6)
        XCTAssertEqual(m.rows, 4)
        XCTAssertGreaterThanOrEqual(m.icon, 40)
    }

    func testHitDistinguishesCentreAndEdgeWithHysteresis() {
        let metrics = GridMetrics(size: .init(width: 720, height: 500), layout: Layout(), caption: 25)
        let point = metrics.iconCenter(2)
        XCTAssertEqual(metrics.hit(point), .center(2))
        XCTAssertEqual(metrics.hit(CGPoint(x: point.x - metrics.icon * 0.45, y: point.y)), .before(2))
        XCTAssertEqual(metrics.hit(CGPoint(x: point.x + metrics.icon * 0.45, y: point.y)), .after(2))
        XCTAssertTrue(metrics.isInsideFolderExitZone(CGPoint(x: point.x + metrics.icon * 0.34, y: point.y), index: 2))
        XCTAssertFalse(metrics.isInsideFolderExitZone(CGPoint(x: point.x + metrics.icon * 0.45, y: point.y), index: 2))
    }

    func testLogicalPagesAndManualBlanksArePreserved() {
        let tiles = [Tile(id: UUID()), Tile(id: UUID(), isGap: true), Tile(id: UUID())]
        let pages = GridSlice.split([tiles, [], [tiles[0]]], capacity: 2)
        XCTAssertEqual(pages.map(\.items), [Array(tiles.prefix(2)), [tiles[2]], [], [tiles[0]]])
        XCTAssertEqual(pages.map(\.logicalPage), [0, 0, 1, 2])
        XCTAssertEqual(pages.map(\.start), [0, 2, 0, 0])
        for count in [0, 1, 10, 50, 200, 500, 2000] {
            let items = (0..<count).map { _ in Tile(id: UUID()) }
            let result = GridSlice.split([items], capacity: 24)
            XCTAssertEqual(result.count, max(1, (count + 23) / 24))
            XCTAssertEqual(result.flatMap(\.items), items)
        }
    }

    func testQuickDimensionsNoCaptions() {
        let result = GridMetrics(size: .init(width: 280, height: 400),
                                 layout: Layout.panel(icon: 64),
                                 caption: 25,
                                 quickCount: 6)
        XCTAssertEqual(result.caption, 0)
        XCTAssertGreaterThanOrEqual(result.columns, 1)
        XCTAssertGreaterThanOrEqual(result.rows, 1)
    }

    func testHoverAndEdgeTimersRestart() {
        var hover = GridHover()
        XCTAssertFalse(hover.dwell(.center(3), now: 0))
        XCTAssertFalse(hover.dwell(.center(3), now: 0.1))
        XCTAssertFalse(hover.dwell(.before(3), now: 0.33))
        XCTAssertFalse(hover.dwell(.center(3), now: 0.51))
        XCTAssertTrue(hover.dwell(.center(3), now: 0.96))
        XCTAssertFalse(hover.dwell(.edge(1), now: 1.2))
        XCTAssertTrue(hover.dwell(.edge(1), now: 1.9))
        XCTAssertFalse(hover.dwell(.edge(1), now: 1.95))
    }

    func testWheelCoalescesTicksAndGestureCanReverse() {
        var swipe = GridSwipe()
        XCTAssertEqual(swipe.wheel(-3, now: 1), 1)
        XCTAssertEqual(swipe.wheel(-3, now: 1.05), 0)
        XCTAssertEqual(swipe.wheel(-3, now: 1.13), 0)
        XCTAssertEqual(swipe.wheel(3, now: 1.6), -1)
        swipe.track(-110, now: 2)
        swipe.track(109, now: 2.03)
        XCTAssertEqual(swipe.finish(width: 500, now: 2.04), 0)
        swipe.track(-130, now: 3)
        XCTAssertEqual(swipe.finish(width: 500, now: 3.05), 1)
        XCTAssertEqual(swipe.finish(width: 500, now: 3.1), 0)
    }

    func testDragStateMachineLocksFolderTargetAndFreezesPositions() {
        let items = (0..<5).map { _ in Tile(id: UUID()) }
        let metrics = GridMetrics(size: .init(width: 720, height: 500), layout: Layout(), caption: 25)
        let targetCenter = metrics.iconCenter(1)
        var tracker = DragStateTracker()
        tracker.lift([items[0].id], insideFolder: nil)
        let first = tracker.updateHover(ids: [items[0].id], hit: .center(1), point: targetCenter,
                                        metrics: metrics, items: items, canGroup: true, folders: [], now: 1.0)
        XCTAssertFalse(first.groupReady)
        XCTAssertEqual(first.lockedTargetIndex, 1)

        // Hover preview freezes positions so target app NEVER flees.
        let hoverDrop = GridDrop(hit: .center(1), group: false, groupHover: true, ids: [items[0].id])
        XCTAssertEqual(hoverDrop.positions(in: items), Array(items.indices))

        // After dwell duration, promotes to folderCreating.
        let ready = tracker.updateHover(ids: [items[0].id], hit: .center(1), point: targetCenter,
                                        metrics: metrics, items: items, canGroup: true, folders: [], now: 1.4)
        XCTAssertTrue(ready.groupReady)
        XCTAssertEqual(ready.lockedTargetIndex, 1)
    }

    func testDropUsesLogicalCoordinatesAndAvoidsNesting() {
        let first = Tile(id: UUID())
        let target = Tile(id: UUID())
        let slice = GridSlice(logicalPage: 2, start: 24, items: [first, target])
        var drop = GridDrop(hit: .center(1), group: false, ids: [first.id])
        guard case .after(target.id) = drop.placement(in: slice, folder: nil, name: "A") else {
            return XCTFail("未停留时应排序")
        }
        drop.group = true
        guard case .group(target.id, "A") = drop.placement(in: slice, folder: nil, name: "A") else {
            return XCTFail("中心停留后应创建分组")
        }
        let folder = UUID()
        guard case .inside(folder, 26) = drop.placement(in: slice, folder: folder, name: "A") else {
            return XCTFail("组内排序不能嵌套")
        }
        drop.hit = .before(6)
        guard case .slot(2, 30) = drop.placement(in: slice, folder: nil, name: "A") else {
            return XCTFail("空白格应使用逻辑地址")
        }
    }

    func testReorderPreviewKeepsOriginalUntilRelease() {
        let items = (0..<5).map { _ in Tile(id: UUID()) }
        let drag = GridDrop(hit: .after(3), group: false, ids: [items[0].id, items[1].id])
        XCTAssertEqual(drag.positions(in: items), [0, 1, 0, 1, 4])
        let back = GridDrop(hit: .before(0), group: false, ids: [items[4].id])
        XCTAssertEqual(back.positions(in: items), [1, 2, 3, 4, 4])
        let external = GridDrop(hit: .before(2), group: false, ids: [UUID()])
        XCTAssertEqual(external.positions(in: items), [0, 1, 3, 4, 5])
    }
}
