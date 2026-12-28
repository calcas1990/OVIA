import XCTest
import SwiftUI
@testable import OVIA

final class PanelTests: XCTestCase {
    func testColumnsCompactAdaptation() {
        XCTAssertEqual([1, 2, 3, 4, 5, 6, 7, 12, 13, 20].map(QuickPanelPositioner.columns(for:)),
                       [1, 2, 3, 4, 5, 3, 4, 4, 5, 5])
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

    func testDockMagnificationRaisesPanelAndArrowTracksOVIA() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 58, width: 1440, height: 814)
        let config = DockConfiguration(orientation: .bottom, tileSize: 40, magnificationEnabled: true, largeSize: 78, autoHide: false)
        let size = QuickPanelPositioner.panelSize(appCount: 6, iconSize: 64, density: 1, fixedColumns: 0, visibleFrame: visible, side: .bottom)
        let oviaX: CGFloat = 720

        // Cursor far away -> resting height & centered arrow.
        let restAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                              triggerPoint: CGPoint(x: oviaX, y: 28),
                                                              cursorPoint: CGPoint(x: 100, y: 600),
                                                              configuration: config)
        let restPlacement = QuickPanelPositioner.resolve(anchor: restAnchor, size: size)

        // Cursor directly on OVIA -> panel lifts cleanly above magnified icon.
        let magAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                             triggerPoint: CGPoint(x: oviaX, y: 28),
                                                             cursorPoint: CGPoint(x: oviaX, y: 30),
                                                             configuration: config)
        let magPlacement = QuickPanelPositioner.resolve(anchor: magAnchor, size: size,
                                                        stabilizedAxisOrigin: restPlacement.frame.minX)
        XCTAssertGreaterThan(magPlacement.frame.minY, restPlacement.frame.minY + 20)

        // Cursor moves LEFT of OVIA -> OVIA shifts slightly RIGHT, arrow shifts RIGHT (never follows cursor left).
        let leftCursorAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                                    triggerPoint: CGPoint(x: oviaX, y: 28),
                                                                    cursorPoint: CGPoint(x: oviaX - 60, y: 30),
                                                                    configuration: config)
        let leftCursorPlacement = QuickPanelPositioner.resolve(anchor: leftCursorAnchor, size: size,
                                                               stabilizedAxisOrigin: restPlacement.frame.minX)
        XCTAssertGreaterThan(leftCursorPlacement.tipOffset, restPlacement.tipOffset)
        XCTAssertEqual(leftCursorPlacement.frame.minX, restPlacement.frame.minX)

        // Cursor moves RIGHT of OVIA -> OVIA shifts slightly LEFT, arrow shifts LEFT (never follows cursor right).
        let rightCursorAnchor = QuickPanelPositioner.estimatedAnchor(screen: screen, visible: visible,
                                                                     triggerPoint: CGPoint(x: oviaX, y: 28),
                                                                     cursorPoint: CGPoint(x: oviaX + 60, y: 30),
                                                                     configuration: config)
        let rightCursorPlacement = QuickPanelPositioner.resolve(anchor: rightCursorAnchor, size: size,
                                                                stabilizedAxisOrigin: restPlacement.frame.minX)
        XCTAssertLessThan(rightCursorPlacement.tipOffset, restPlacement.tipOffset)
        XCTAssertEqual(rightCursorPlacement.frame.minX, restPlacement.frame.minX)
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

    @MainActor func testPanelDoesNotAddSecondWindowShadow() {
        let panel = Windows.make(.quick, frame: CGRect(x: 100, y: 100, width: 480, height: 140))
        defer { panel.close() }
        XCTAssertFalse(panel.hasShadow)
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
}
