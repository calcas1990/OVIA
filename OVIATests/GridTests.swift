import SwiftUI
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
        // Continues turning when held past repeatInterval (~0.70s)
        XCTAssertTrue(hover.dwell(.edge(1), now: 2.61))
        // Switching directly to opposite edge restarts initial delay
        XCTAssertFalse(hover.dwell(.edge(-1), now: 2.70))
        XCTAssertFalse(hover.dwell(.edge(-1), now: 3.10))
        XCTAssertTrue(hover.dwell(.edge(-1), now: 3.17))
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

    func testFullScreenUnifiedBlockLayoutAcrossScreens() {
        let screens: [(CGSize, CGFloat)] = [
            (CGSize(width: 1440, height: 900), 0),     // No notch
            (CGSize(width: 1512, height: 982), 38),    // 14" MacBook Pro notch
            (CGSize(width: 1728, height: 1117), 38),   // 16" MacBook Pro notch
            (CGSize(width: 1920, height: 1080), 0),    // 1080p external
            (CGSize(width: 2560, height: 1440), 0),    // 1440p external
            (CGSize(width: 3840, height: 2160), 0),    // 4K external
            (CGSize(width: 5120, height: 2160), 0),    // 5K2K ultrawide external
        ]
        for layout in [Layout(columns: 7, rows: 5), Layout(columns: 6, rows: 4)] {
            for (size, safeTop) in screens {
                let block = FullScreenBlockMetrics.compute(
                    screenSize: size,
                    safeTop: safeTop,
                    layout: layout,
                    showNames: true,
                    fontSize: 13,
                    showDots: true
                )
                XCTAssertGreaterThanOrEqual(block.searchTop, max(safeTop, 28) + 44, "Failed safe top for \(size)")
                let visualGap = block.searchToGridGap + (block.gridMetrics.iconCenter(0).y - block.gridMetrics.icon * 0.5)
                XCTAssertGreaterThanOrEqual(visualGap, 60, "Gap too tight for \(size): \(visualGap)")
                XCTAssertLessThanOrEqual(visualGap, 120, "Gap too wide for \(size): \(visualGap)")
                XCTAssertGreaterThanOrEqual(block.dotsTopGap, 44, "Dots too close to bottom row for \(size)")
                let totalBottom = block.searchTop + block.searchHeight + block.searchToGridGap + block.gridHeight + block.dotsTopGap + block.dotsHeight
                XCTAssertLessThan(totalBottom, size.height, "Block overflows bottom for \(size)")
                XCTAssertGreaterThan(size.height - totalBottom, 20, "Insufficient bottom clearance for \(size)")

                // Page indicator center must stay proportionally anchored in the lower screen band (~88%–93% from top),
                // never floating up into the middle of large/4K/5K displays.
                let dotsMidRatio = (totalBottom - block.dotsHeight * 0.5) / size.height
                XCTAssertGreaterThanOrEqual(dotsMidRatio, 0.88, "Page dots floated too high (\(dotsMidRatio)) on \(size)")
                XCTAssertLessThanOrEqual(dotsMidRatio, 0.94, "Page dots sat too close to bottom edge (\(dotsMidRatio)) on \(size)")

                // Search bar top must stay in a balanced upper band (not hugging the top edge and not drooping past 17.5% on 4K/5K displays).
                let searchTopRatio = block.searchTop / size.height
                XCTAssertGreaterThanOrEqual(searchTopRatio, 0.08, "Search bar sat too high (\(searchTopRatio)) on \(size)")
                XCTAssertLessThanOrEqual(searchTopRatio, 0.175, "Search bar drooped too low (\(searchTopRatio)) on \(size)")

                // Increasing safeTop pushes searchTop down safely
                let notched = FullScreenBlockMetrics.compute(
                    screenSize: size,
                    safeTop: safeTop + 48,
                    layout: layout,
                    showNames: true,
                    fontSize: 13,
                    showDots: true
                )
                XCTAssertGreaterThan(notched.searchTop, block.searchTop)
                XCTAssertGreaterThanOrEqual(notched.searchTop, max(safeTop + 48, 28) + 44)
            }
        }

        let winInsets = GridInsets.window(for: CGSize(width: 960, height: 680))
        XCTAssertGreaterThanOrEqual(winInsets.searchTop, 36)
        XCTAssertGreaterThanOrEqual(winInsets.dotsBottom, 28)
    }

    func testDragWheelDiscreteCooldownAndTrackpadSingleTurnLock() {
        var wheel = GridDragWheel()

        // Discrete vertical wheel down (-1) -> next page (+1), burst within 0.25s cooldown is absorbed
        XCTAssertEqual(wheel.step(dx: 0, dy: -1, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.00), 1)
        XCTAssertEqual(wheel.step(dx: 0, dy: -3, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.08), 0)
        XCTAssertEqual(wheel.step(dx: 0, dy: -2, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.20), 0)
        // After cooldown (>= 0.25s), next notch turns one more page
        XCTAssertEqual(wheel.step(dx: 0, dy: -1, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.28), 1)
        // Immediate opposite wheel notch (>= 0.08s) turns back (-1)
        XCTAssertEqual(wheel.step(dx: 0, dy: 1, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.40), -1)
        // Horizontal discrete tilt wheel also turns pages
        XCTAssertEqual(wheel.step(dx: -2, dy: 0, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.70), 1)
        XCTAssertEqual(wheel.step(dx: 2, dy: 0, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: false, now: 1.85), -1)

        // Trackpad two-finger swipe accumulates to threshold and fires ONCE per gesture segment
        XCTAssertEqual(wheel.step(dx: -20, dy: 2, began: true, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: true, now: 3.00), 0)
        XCTAssertEqual(wheel.step(dx: -26, dy: 1, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: true, now: 3.03), 1)
        // Continued swipe in same gesture must NOT multi-jump
        XCTAssertEqual(wheel.step(dx: -90, dy: 0, began: false, endedOrCancelled: false,
                                  isMomentum: false, isTrackpadGesture: true, now: 3.08), 0)
        XCTAssertEqual(wheel.step(dx: -40, dy: 0, began: false, endedOrCancelled: true,
                                  isMomentum: false, isTrackpadGesture: true, now: 3.12), 0)
        // Inertial momentum after fingers lift must NEVER turn another page
        XCTAssertEqual(wheel.step(dx: -80, dy: 0, began: false, endedOrCancelled: false,
                                  isMomentum: true, isTrackpadGesture: true, now: 3.18), 0)
        // Fresh second trackpad swipe turns cleanly again
        XCTAssertEqual(wheel.step(dx: 48, dy: 0, began: true, endedOrCancelled: true,
                                  isMomentum: false, isTrackpadGesture: true, now: 3.40), -1)
    }

    func testLargeDisplayIconSizeScalesUpTo160SliderAndPassesValidation() {
        var largeLayout = Layout(columns: 11, rows: 5)
        largeLayout.icon = 160
        largeLayout.density = 2
        XCTAssertTrue(largeLayout.valid(), "Layout with 160pt icon slider maximum must pass validation")

        let ultraScreen = CGSize(width: 5120, height: 2160)
        var previousRendered: CGFloat = 0
        for sliderValue in [72.0, 104.0, 132.0, 160.0] {
            largeLayout.icon = sliderValue
            let block = FullScreenBlockMetrics.compute(
                screenSize: ultraScreen,
                safeTop: 0,
                layout: largeLayout,
                showNames: true,
                fontSize: 13,
                showDots: true
            )
            let m = block.gridMetrics
            let gridBottom = block.searchTop + block.searchHeight + block.searchToGridGap + block.gridHeight
            let totalBottom = gridBottom + block.dotsTopGap + block.dotsHeight
            XCTAssertGreaterThan(m.icon, previousRendered, "Rendered icon must grow as slider moves to \(sliderValue)")
            XCTAssertLessThanOrEqual(m.width * CGFloat(m.columns), block.contentWidth + 0.5)
            XCTAssertLessThanOrEqual(totalBottom, ultraScreen.height)
            previousRendered = m.icon
        }
        XCTAssertGreaterThan(previousRendered, 200, "160pt slider on 5K2K Full Screen must render substantially larger than the old 128pt ceiling")

        // Compact 1440x900 screen with 160pt slider still fits 100% cleanly without overflow
        let compactBlock = FullScreenBlockMetrics.compute(
            screenSize: CGSize(width: 1440, height: 900),
            safeTop: 0,
            layout: largeLayout,
            showNames: true,
            fontSize: 13,
            showDots: true
        )
        let compactGridBottom = compactBlock.searchTop + compactBlock.searchHeight + compactBlock.searchToGridGap + compactBlock.gridHeight
        let compactTotalBottom = compactGridBottom + compactBlock.dotsTopGap + compactBlock.dotsHeight
        XCTAssertLessThanOrEqual(compactBlock.gridMetrics.width * CGFloat(compactBlock.gridMetrics.columns), compactBlock.contentWidth + 0.5)
        XCTAssertLessThan(compactTotalBottom, 900)
    }

    func testExpandedFolderCardCentersInFullScreenAndWindowViewports() {
        // 1. Full Screen viewports across laptop, 1440p, ultrawide 3440x1440, and 4K/5K displays
        let fullScreenSizes: [(CGSize, CGFloat)] = [
            (CGSize(width: 1440, height: 900), 0),
            (CGSize(width: 1728, height: 1117), 38),
            (CGSize(width: 2560, height: 1440), 0),
            (CGSize(width: 3440, height: 1440), 0),
            (CGSize(width: 3840, height: 2160), 0),
        ]
        for (screenSize, safeTop) in fullScreenSizes {
            let block = FullScreenBlockMetrics.compute(
                screenSize: screenSize,
                safeTop: safeTop,
                layout: Layout(columns: 7, rows: 5),
                showNames: true,
                fontSize: 13,
                showDots: true
            )
            let searchBottom = block.searchTop + block.searchHeight
            let gridTopOffset = searchBottom + block.searchToGridGap
            let gridAreaSize = CGSize(width: screenSize.width, height: screenSize.height - gridTopOffset)
            let geo = LauncherGrid<EmptyView, EmptyView>.folderCardGeometry(
                gridAreaSize: gridAreaSize,
                horizontalInset: block.horizontalInset,
                fullScreen: true,
                viewportHeight: screenSize.height,
                gridTopOffset: gridTopOffset
            )
            let globalCardCenterY = gridTopOffset + geo.gridAreaSize.height * 0.5 + geo.verticalShift
            XCTAssertEqual(globalCardCenterY, screenSize.height * 0.5, accuracy: 1.5,
                           "Expanded folder card must be centered vertically in Full Screen \(screenSize)")
            let globalCardTop = globalCardCenterY - geo.height * 0.5
            XCTAssertGreaterThan(globalCardTop, searchBottom + 12,
                                 "Centered folder card must never collide with the search capsule on \(screenSize)")
        }

        // 2. Window mode viewports from minimum size up to large window
        let minWin = GridMetrics.minimumWindowSize(columns: 6, rows: 4, showNames: true, fontSize: 13)
        for winSize in [minWin, CGSize(width: 960, height: 680), CGSize(width: 1280, height: 860)] {
            let insets = GridInsets.window(for: winSize)
            let searchBottom = insets.searchTop + 48
            let gridTopOffset = searchBottom + insets.topGap
            let gridAreaSize = CGSize(width: winSize.width, height: winSize.height - gridTopOffset)
            let geo = LauncherGrid<EmptyView, EmptyView>.folderCardGeometry(
                gridAreaSize: gridAreaSize,
                horizontalInset: insets.horizontal,
                fullScreen: false,
                viewportHeight: winSize.height,
                gridTopOffset: gridTopOffset
            )
            let globalCardCenterY = gridTopOffset + geo.gridAreaSize.height * 0.5 + geo.verticalShift
            XCTAssertEqual(globalCardCenterY, winSize.height * 0.5, accuracy: 1.5,
                           "Expanded folder card must be centered vertically in Window Mode \(winSize)")
            let globalCardTop = globalCardCenterY - geo.height * 0.5
            XCTAssertGreaterThanOrEqual(globalCardTop, searchBottom + 6,
                                        "Centered folder card must stay below search bar in Window Mode \(winSize)")
        }
    }
}
