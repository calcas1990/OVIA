import Foundation
import CoreGraphics

enum Side {
    case left, right, bottom

    init(_ dockSide: DockSide) {
        switch dockSide {
        case .left: self = .left
        case .right: self = .right
        case .bottom: self = .bottom
        }
    }

    var dockSide: DockSide {
        switch self {
        case .left: return .left
        case .right: return .right
        case .bottom: return .bottom
        }
    }
}

/// Compatibility façade backed by `QuickPanelPositioner`.
struct PanelGeometry: Equatable {
    let side: Side
    let frame: CGRect
    let tip: CGFloat

    static func columns(_ count: Int) -> Int {
        QuickPanelPositioner.columns(for: count)
    }

    init(placement: QuickPanelPlacement) {
        side = Side(placement.side)
        frame = placement.frame
        tip = placement.tipOffset
    }

    init(screen: CGRect, visible: CGRect, point: CGPoint, size: CGSize) {
        let inferredSide: DockSide
        let left = point.x - screen.minX
        let right = screen.maxX - point.x
        let bottom = point.y - screen.minY
        if visible.minX - screen.minX > 8 && point.x < visible.minX + 20 { inferredSide = .left }
        else if screen.maxX - visible.maxX > 8 && point.x > visible.maxX - 20 { inferredSide = .right }
        else if visible.minY - screen.minY > 8 && point.y < visible.minY + 20 { inferredSide = .bottom }
        else if min(left, right) < min(100, bottom) { inferredSide = left < right ? .left : .right }
        else { inferredSide = .bottom }

        let config = DockConfiguration(
            orientation: inferredSide,
            tileSize: 48,
            magnificationEnabled: false,
            largeSize: 48,
            autoHide: false
        )
        let anchor = QuickPanelPositioner.estimatedAnchor(
            screen: screen,
            visible: visible,
            triggerPoint: point,
            cursorPoint: point,
            configuration: config
        )
        let resolved = QuickPanelPositioner.resolve(anchor: anchor, size: size)
        self.init(placement: resolved)
    }
}
