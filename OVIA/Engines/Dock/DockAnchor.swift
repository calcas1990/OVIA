import Foundation
import CoreGraphics

enum DockAnchorSource: String, Equatable {
    /// Retrieved from macOS Accessibility API (only when already granted by the user).
    case accessibilityExact
    /// Estimated using trigger coordinates, public NSScreen.visibleFrame, and read-only Dock defaults.
    case dockModelEstimated
}

/// Layer A: Independent geometric description of the OVIA icon inside the system Dock.
struct DockAnchor: Equatable {
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let side: DockSide
    /// Resting visual center of OVIA's Dock icon (AppKit screen coordinates).
    let baseCenter: CGPoint
    /// Current visual center including live magnification displacement.
    let currentCenter: CGPoint
    /// Current bounding rect of OVIA's Dock icon (AppKit screen coordinates).
    let currentIconRect: CGRect
    /// Visual extent (height for bottom Dock, width for left/right Dock) of the tallest
    /// visible magnified neighbor icon that the panel must clear.
    let obstacleEdge: CGFloat
    /// Static thickness of the Dock shelf along the screen edge.
    let dockThickness: CGFloat
    let source: DockAnchorSource

    /// Coordinate along the Dock axis (x for bottom, y for left/right).
    var axisCoordinate: CGFloat {
        switch side {
        case .bottom: return currentCenter.x
        case .left, .right: return currentCenter.y
        }
    }
}

/// Layers B & C: Resolved panel frame and arrow tip offset (in local panel coordinates).
struct QuickPanelPlacement: Equatable {
    let side: DockSide
    /// Full window frame of the panel (including arrow height on the Dock-facing edge).
    let frame: CGRect
    /// Local coordinate of the arrow tip along the Dock-facing edge.
    /// - For `.bottom`: distance from `frame.minX` (in `[safeMin, width - safeMin]`).
    /// - For `.left`/`.right`: distance from `frame.maxY` (top-down SwiftUI coordinate).
    let tipOffset: CGFloat
    /// Gap maintained between the arrow tip and the static Dock shelf edge.
    let clearance: CGFloat
}
