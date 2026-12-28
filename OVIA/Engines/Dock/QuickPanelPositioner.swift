import Foundation
import CoreGraphics

enum QuickPanelPositioner {
    static let cornerRadius: CGFloat = 26
    static let arrowWidth: CGFloat = 22
    static let arrowHeight: CGFloat = 10
    /// Exceeds the macOS 27 active Liquid Glass directional SDF shadow reach
    /// (measured ~28pt top, ~36pt sides, ~44pt bottom) so all window edges stay alpha=0.
    static let haloInset: CGFloat = 48
    static let defaultClearance: CGFloat = 10
    static let screenMargin: CGFloat = 12

    /// Expands the placement frame by a transparent gutter so Liquid Glass SDF
    /// specular rims and arrow tips are never clipped by the window frame.
    static func windowFrame(for placementFrame: CGRect) -> CGRect {
        placementFrame.insetBy(dx: -haloInset, dy: -haloInset)
    }

    /// Safe minimum distance from either panel edge to the arrow tip so the arrow
    /// never crosses or crowds the continuous rounded corners.
    static var arrowSafeInset: CGFloat {
        cornerRadius + arrowWidth * 0.5 + 6
    }

    /// Compact column count for Quick Panel matching native Dock fan/grid balance.
    static func columns(for count: Int) -> Int {
        switch count {
        case ...1: return 1
        case 2...5: return count
        case 6: return 3
        case 7...12: return 4
        default: return 5
        }
    }

    /// Computes total panel window size (including padding and arrow height) purely from
    /// user-added app count, icon size, and density. Zero space reserved for titles/buttons/labels.
    static func panelSize(appCount: Int,
                          iconSize: CGFloat,
                          density: Int,
                          fixedColumns: Int,
                          visibleFrame: CGRect,
                          side: DockSide) -> CGSize {
        let clampedDensity = min(2, max(0, density))
        let icon = min(84, max(48, iconSize))
        let gap = CGFloat([18, 24, 32][clampedDensity])
        let padH: CGFloat = 30
        let padV: CGFloat = 28
        let arrowPadX: CGFloat = side == .bottom ? 0 : arrowHeight
        let arrowPadY: CGFloat = side == .bottom ? arrowHeight : 0

        let effectiveCount = max(1, appCount)
        let desiredCols = fixedColumns > 0 ? fixedColumns : columns(for: effectiveCount)
        let maxFitCols = max(1, Int((visibleFrame.width - screenMargin * 2 - padH * 2 - arrowPadX + gap) / (icon + gap)))
        let cols = max(1, min(desiredCols, maxFitCols))
        let rows = max(1, (effectiveCount + cols - 1) / cols)

        let rawW = CGFloat(cols) * icon + CGFloat(max(0, cols - 1)) * gap + padH * 2 + arrowPadX + 4
        let rawH = CGFloat(rows) * icon + CGFloat(max(0, rows - 1)) * gap + padV * 2 + arrowPadY + 4

        let maxW = max(140, visibleFrame.width - screenMargin * 2)
        let maxH = max(120, visibleFrame.height * 0.72)
        return CGSize(width: min(maxW, ceil(rawW)), height: min(maxH, ceil(rawH)))
    }

    /// 7-step geometry resolver keeping Dock anchor, panel body, and arrow offset independent.
    /// When `stabilizedOrigin` is provided, small target shifts prefer moving only the arrow tip
    /// so the panel body stays calm instead of wobbling left/right.
    static func resolve(anchor: DockAnchor,
                        size: CGSize,
                        clearance: CGFloat = defaultClearance,
                        stabilizedAxisOrigin: CGFloat? = nil) -> QuickPanelPlacement {
        let visible = anchor.visibleFrame
        let screen = anchor.screenFrame
        let bounds = CGRect(
            x: visible.minX + screenMargin,
            y: visible.minY + screenMargin,
            width: max(40, visible.width - screenMargin * 2),
            height: max(40, visible.height - screenMargin * 2)
        )
        let w = min(size.width, bounds.width)
        let h = min(size.height, bounds.height)
        let safeInsetX = min(arrowSafeInset, w * 0.5 - 2)
        let safeInsetY = min(arrowSafeInset, h * 0.5 - 2)

        switch anchor.side {
        case .bottom:
            // Step 1-2: Vertical clearance above the tallest magnified Dock icon facing edge.
            let shelfTop = max(visible.minY, screen.minY + anchor.dockThickness)
            let targetBottomEdge = max(anchor.iconFacingEdge, anchor.obstacleEdge, shelfTop)
            let idealY = targetBottomEdge + clearance
            let y = min(max(idealY, bounds.minY), bounds.maxY - h)

            // Step 3-4: Ideal horizontal body position centered on OVIA icon, clamped to screen.
            var x: CGFloat
            if let kept = stabilizedAxisOrigin {
                let candidateTip = anchor.currentCenter.x - kept
                let minTip = safeInsetX
                let maxTip = w - safeInsetX
                if candidateTip >= minTip && candidateTip <= maxTip {
                    x = kept
                } else if candidateTip < minTip {
                    x = anchor.currentCenter.x - minTip
                } else {
                    x = anchor.currentCenter.x - maxTip
                }
            } else {
                x = anchor.currentCenter.x - w * 0.5
            }
            x = min(max(x, bounds.minX), bounds.maxX - w)

            // Step 5: Convert icon center into panel local coordinates and clamp to safe zone.
            let rawTip = anchor.currentCenter.x - x
            let tip = min(max(rawTip, safeInsetX), w - safeInsetX)
            return QuickPanelPlacement(side: .bottom,
                                       frame: CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded()),
                                       tipOffset: tip.rounded(),
                                       clearance: clearance)

        case .left:
            let shelfRight = max(visible.minX, screen.minX + anchor.dockThickness)
            let targetLeftEdge = max(anchor.iconFacingEdge, anchor.obstacleEdge, shelfRight)
            let idealX = targetLeftEdge + clearance
            let x = min(max(idealX, bounds.minX), bounds.maxX - w)

            var y: CGFloat
            if let kept = stabilizedAxisOrigin {
                let candidateTopOffset = (kept + h) - anchor.currentCenter.y
                if candidateTopOffset >= safeInsetY && candidateTopOffset <= h - safeInsetY {
                    y = kept
                } else if candidateTopOffset < safeInsetY {
                    y = anchor.currentCenter.y + safeInsetY - h
                } else {
                    y = anchor.currentCenter.y + (h - safeInsetY) - h
                }
            } else {
                y = anchor.currentCenter.y - h * 0.5
            }
            y = min(max(y, bounds.minY), bounds.maxY - h)

            let rawTip = (y + h) - anchor.currentCenter.y
            let tip = min(max(rawTip, safeInsetY), h - safeInsetY)
            return QuickPanelPlacement(side: .left,
                                       frame: CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded()),
                                       tipOffset: tip.rounded(),
                                       clearance: clearance)

        case .right:
            let shelfLeft = min(visible.maxX, screen.maxX - anchor.dockThickness)
            let targetRightEdge = min(anchor.iconFacingEdge, anchor.obstacleEdge, shelfLeft)
            let idealX = targetRightEdge - clearance - w
            let x = min(max(idealX, bounds.minX), bounds.maxX - w)

            var y: CGFloat
            if let kept = stabilizedAxisOrigin {
                let candidateTopOffset = (kept + h) - anchor.currentCenter.y
                if candidateTopOffset >= safeInsetY && candidateTopOffset <= h - safeInsetY {
                    y = kept
                } else if candidateTopOffset < safeInsetY {
                    y = anchor.currentCenter.y + safeInsetY - h
                } else {
                    y = anchor.currentCenter.y + (h - safeInsetY) - h
                }
            } else {
                y = anchor.currentCenter.y - h * 0.5
            }
            y = min(max(y, bounds.minY), bounds.maxY - h)

            let rawTip = (y + h) - anchor.currentCenter.y
            let tip = min(max(rawTip, safeInsetY), h - safeInsetY)
            return QuickPanelPlacement(side: .right,
                                       frame: CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded()),
                                       tipOffset: tip.rounded(),
                                       clearance: clearance)
        }
    }

    /// Builds an estimated `DockAnchor` from trigger point, screen geometry, and read-only Dock configuration.
    static func estimatedAnchor(screen: CGRect,
                                visible: CGRect,
                                triggerPoint: CGPoint,
                                cursorPoint: CGPoint,
                                configuration: DockConfiguration) -> DockAnchor {
        let side = configuration.orientation
        let baseThickness = configuration.estimatedBaseThickness
        let baseTile = configuration.tileSize

        switch side {
        case .bottom:
            let shelfBottom = screen.minY
            let baseCenterX = min(max(triggerPoint.x, screen.minX + baseTile * 0.5), screen.maxX - baseTile * 0.5)
            let baseCenterY = shelfBottom + 8 + baseTile * 0.5
            let inDockBand = cursorPoint.y >= screen.minY &&
                             cursorPoint.y <= screen.minY + max(baseThickness, configuration.largeSize + 24) &&
                             cursorPoint.x >= screen.minX && cursorPoint.x <= screen.maxX
            let shift = inDockBand ? configuration.lateralShiftForAnchor(anchorCoord: baseCenterX, cursorCoord: cursorPoint.x) : 0
            let currentCenterX = min(max(baseCenterX + shift, screen.minX + baseTile * 0.5), screen.maxX - baseTile * 0.5)
            let oviaExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: cursorPoint.x - baseCenterX) : baseTile
            let peakExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: 0) : baseTile
            let iconRect = CGRect(x: currentCenterX - oviaExtent * 0.5,
                                  y: shelfBottom + 8,
                                  width: oviaExtent,
                                  height: oviaExtent)
            // Keep clearance tight above the visual top edge of the tallest nearby magnified icon.
            let obstacleTop = shelfBottom + 8 + peakExtent
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .bottom,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: currentCenterX, y: iconRect.midY),
                currentIconRect: iconRect,
                obstacleEdge: obstacleTop,
                dockThickness: max(visible.minY - screen.minY, baseThickness),
                source: .dockModelEstimated
            )

        case .left:
            let shelfLeft = screen.minX
            let baseCenterY = min(max(triggerPoint.y, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5)
            let baseCenterX = shelfLeft + 8 + baseTile * 0.5
            let inDockBand = cursorPoint.x >= screen.minX &&
                             cursorPoint.x <= screen.minX + max(baseThickness, configuration.largeSize + 24) &&
                             cursorPoint.y >= screen.minY && cursorPoint.y <= screen.maxY
            let shift = inDockBand ? configuration.lateralShiftForAnchor(anchorCoord: baseCenterY, cursorCoord: cursorPoint.y) : 0
            let currentCenterY = min(max(baseCenterY + shift, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5)
            let oviaExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: cursorPoint.y - baseCenterY) : baseTile
            let peakExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: 0) : baseTile
            let iconRect = CGRect(x: shelfLeft + 8,
                                  y: currentCenterY - oviaExtent * 0.5,
                                  width: oviaExtent,
                                  height: oviaExtent)
            let obstacleRight = shelfLeft + 8 + peakExtent
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .left,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: iconRect.midX, y: currentCenterY),
                currentIconRect: iconRect,
                obstacleEdge: obstacleRight,
                dockThickness: max(visible.minX - screen.minX, baseThickness),
                source: .dockModelEstimated
            )

        case .right:
            let shelfRight = screen.maxX
            let baseCenterY = min(max(triggerPoint.y, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5)
            let baseCenterX = shelfRight - 8 - baseTile * 0.5
            let inDockBand = cursorPoint.x <= screen.maxX &&
                             cursorPoint.x >= screen.maxX - max(baseThickness, configuration.largeSize + 24) &&
                             cursorPoint.y >= screen.minY && cursorPoint.y <= screen.maxY
            let shift = inDockBand ? configuration.lateralShiftForAnchor(anchorCoord: baseCenterY, cursorCoord: cursorPoint.y) : 0
            let currentCenterY = min(max(baseCenterY + shift, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5)
            let oviaExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: cursorPoint.y - baseCenterY) : baseTile
            let peakExtent = inDockBand ? configuration.magnifiedExtent(distanceFromCursor: 0) : baseTile
            let iconRect = CGRect(x: shelfRight - 8 - oviaExtent,
                                  y: currentCenterY - oviaExtent * 0.5,
                                  width: oviaExtent,
                                  height: oviaExtent)
            let obstacleLeft = shelfRight - 8 - peakExtent
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .right,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: iconRect.midX, y: currentCenterY),
                currentIconRect: iconRect,
                obstacleEdge: obstacleLeft,
                dockThickness: max(screen.maxX - visible.maxX, baseThickness),
                source: .dockModelEstimated
            )
        }
    }
}
