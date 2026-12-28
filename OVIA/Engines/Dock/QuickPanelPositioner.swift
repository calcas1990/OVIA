import Foundation
import CoreGraphics
import AppKit

struct DockTileSnapshot: Equatable {
    let url: URL?
    let bundleIdentifier: String?
    let label: String
    let isRunning: Bool
}

enum QuickPanelPositioner {
    static let cornerRadius: CGFloat = 26
    static let arrowWidth: CGFloat = 22
    static let arrowHeight: CGFloat = 10
    /// Exceeds the macOS 27 active Liquid Glass directional SDF shadow reach
    /// (measured ~28pt top, ~36pt sides, ~44pt bottom) so all window edges stay alpha=0.
    static let haloInset: CGFloat = 48
    /// Static clearance from the unmagnified Dock shelf edge so magnified Dock icons and
    /// macOS Dock's floating app-name tooltip pill never collide with the Expanded bubble,
    /// while keeping the perpendicular baseline 100% fixed without vertical hover bounce.
    static let defaultClearance: CGFloat = 58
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

    /// Monotonically expanding column count (1→12) scaling width proportionally with total app count
    /// so large Expanded panels keep a balanced card aspect ratio instead of becoming a narrow tower.
    static func columns(for count: Int) -> Int {
        let n = max(1, count)
        switch n {
        case 1...5:   return n
        case 6...15:  return 5
        case 16...24: return 6
        case 25...35: return 7
        case 36...48: return 8
        case 49...63: return 9
        case 64...80: return 10
        case 81...99: return 11
        default:      return 12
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
        let icon = min(128, max(48, iconSize))
        let gap = CGFloat([18, 24, 32][clampedDensity])
        let padH: CGFloat = 30
        let padV: CGFloat = 28
        let arrowPadX: CGFloat = side == .bottom ? 0 : arrowHeight
        let arrowPadY: CGFloat = side == .bottom ? arrowHeight : 0

        let effectiveCount = max(1, appCount)
        let desiredCols = fixedColumns > 0 ? fixedColumns : columns(for: effectiveCount)
        let usableWidthCap = fixedColumns > 0
            ? (visibleFrame.width - screenMargin * 2)
            : min(visibleFrame.width - screenMargin * 2, max(560, visibleFrame.width * 0.82))
        let maxFitCols = max(1, Int((usableWidthCap - padH * 2 - arrowPadX + gap) / (icon + gap)))
        let cols = max(1, min(desiredCols, maxFitCols))
        let rows = max(1, (effectiveCount + cols - 1) / cols)

        let rawW = CGFloat(cols) * icon + CGFloat(max(0, cols - 1)) * gap + padH * 2 + arrowPadX + 4
        let rawH = CGFloat(rows) * icon + CGFloat(max(0, rows - 1)) * gap + padV * 2 + arrowPadY + 4

        let maxW = max(140, visibleFrame.width - screenMargin * 2)
        let maxH = max(120, visibleFrame.height * 0.66)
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
            // Step 1-2: Strictly anchor vertical baseline to the STATIC unmagnified Dock shelf edge
            // (`visibleFrame.minY` or static base thickness when auto-hidden) — NEVER to dynamic
            // magnified icon heights, preventing any up/down jump on Dock hover.
            let staticShelfTop = max(visible.minY, screen.minY + anchor.dockThickness)
            let idealY = staticShelfTop + clearance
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
            let staticShelfRight = max(visible.minX, screen.minX + anchor.dockThickness)
            let idealX = staticShelfRight + clearance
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
            let staticShelfLeft = min(visible.maxX, screen.maxX - anchor.dockThickness)
            let idealX = staticShelfLeft - clearance - w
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
            let iconRect = CGRect(x: currentCenterX - baseTile * 0.5,
                                  y: shelfBottom + 8,
                                  width: baseTile,
                                  height: baseTile)
            let staticTop = shelfBottom + 8 + baseTile
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .bottom,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: currentCenterX, y: iconRect.midY),
                currentIconRect: iconRect,
                obstacleEdge: staticTop,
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
            let iconRect = CGRect(x: shelfLeft + 8,
                                  y: currentCenterY - baseTile * 0.5,
                                  width: baseTile,
                                  height: baseTile)
            let staticRight = shelfLeft + 8 + baseTile
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .left,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: iconRect.midX, y: currentCenterY),
                currentIconRect: iconRect,
                obstacleEdge: staticRight,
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
            let iconRect = CGRect(x: shelfRight - 8 - baseTile,
                                  y: currentCenterY - baseTile * 0.5,
                                  width: baseTile,
                                  height: baseTile)
            let staticLeft = shelfRight - 8 - baseTile
            return DockAnchor(
                screenFrame: screen,
                visibleFrame: visible,
                side: .right,
                baseCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                currentCenter: CGPoint(x: iconRect.midX, y: currentCenterY),
                currentIconRect: iconRect,
                obstacleEdge: staticLeft,
                dockThickness: max(screen.maxX - visible.maxX, baseThickness),
                source: .dockModelEstimated
            )
        }
    }

    /// Checks whether a screen-space point lies inside the active Dock edge band.
    /// Prevents menu-bar clicks, toolbar button clicks, or random desktop shortcut cursor positions
    /// from ever being mistaken for OVIA's Dock icon position.
    static func isPointInDockBand(_ point: CGPoint,
                                  screen: CGRect,
                                  visible: CGRect,
                                  configuration: DockConfiguration) -> Bool {
        let band = max(configuration.estimatedBaseThickness, configuration.largeSize + 24)
        switch configuration.orientation {
        case .bottom:
            let dockSpan = max(visible.minY - screen.minY, band)
            return point.x >= screen.minX && point.x <= screen.maxX &&
                   point.y >= screen.minY && point.y <= screen.minY + dockSpan
        case .left:
            let dockSpan = max(visible.minX - screen.minX, band)
            return point.y >= screen.minY && point.y <= screen.maxY &&
                   point.x >= screen.minX && point.x <= screen.minX + dockSpan
        case .right:
            let dockSpan = max(screen.maxX - visible.maxX, band)
            return point.y >= screen.minY && point.y <= screen.maxY &&
                   point.x <= screen.maxX && point.x >= screen.maxX - dockSpan
        }
    }

    private static func canonicalDockFileURL(_ url: URL) -> URL {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let p = resolved.path
        if p == "/tmp" {
            return URL(fileURLWithPath: "/private/tmp").standardizedFileURL
        }
        if p.hasPrefix("/tmp/") {
            return URL(fileURLWithPath: "/private" + p).standardizedFileURL
        }
        return resolved
    }

    private static func isTranslocatedOrWrapperMount(_ url: URL?) -> Bool {
        guard let p = url?.path else { return false }
        return p.contains("/Wrapper/")
            || p.contains("/AppTranslocation/")
            || p.hasPrefix("/private/var/folders/")
            || p.hasPrefix("/var/folders/")
    }

    /// Permission-free Dock slot geometry resolver backed by read-only `com.apple.dock`
    /// preferences and `NSWorkspace.shared.runningApplications`.
    /// Prioritizes exact canonical `bundleURL` matching (resolving `/tmp` -> `/private/tmp` symlinks),
    /// deduplicates iOS-on-Mac `/Wrapper/` bundles by `bundleIdentifier`, and computes exact
    /// per-slot live lateral magnification shift when `cursorPoint` hovers inside the Dock band.
    static func estimateDockSlotCenter(bundleURL: URL = Bundle.main.bundleURL,
                                       appName: String = "OVIA",
                                       screen: CGRect,
                                       visible: CGRect,
                                       configuration: DockConfiguration,
                                       cursorPoint: CGPoint? = nil) -> CGPoint? {
        guard let d = UserDefaults(suiteName: "com.apple.dock") else { return nil }
        let showRecents = (d.object(forKey: "show-recents") as? Bool) ?? true
        let pApps = d.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let rApps = showRecents ? (d.array(forKey: "recent-apps") as? [[String: Any]] ?? []) : []
        let pOthers = d.array(forKey: "persistent-others") as? [[String: Any]] ?? []

        func parseTile(_ dict: [String: Any], running: Bool) -> DockTileSnapshot {
            let td = dict["tile-data"] as? [String: Any]
            let label = (td?["file-label"] as? String) ?? ""
            let bundleID = td?["bundle-identifier"] as? String
            var resolvedURL: URL?
            if let fd = td?["file-data"] as? [String: Any],
               let str = fd["_CFURLString"] as? String {
                if let u = URL(string: str), u.isFileURL {
                    resolvedURL = canonicalDockFileURL(u)
                } else {
                    resolvedURL = canonicalDockFileURL(URL(fileURLWithPath: str))
                }
            }
            return DockTileSnapshot(url: resolvedURL, bundleIdentifier: bundleID, label: label, isRunning: running)
        }

        let targetCanonical = canonicalDockFileURL(bundleURL)
        let persistentTiles = pApps.map { parseTile($0, running: false) }
        let persistentURLs = Set(persistentTiles.compactMap(\.url))
        let persistentBundleIDs = Set(persistentTiles.compactMap(\.bundleIdentifier))

        let orderedRunning = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" }
            .enumerated()
            .sorted {
                let d0 = $0.element.launchDate ?? .distantPast
                let d1 = $1.element.launchDate ?? .distantPast
                return d0 == d1 ? $0.offset < $1.offset : d0 < d1
            }
            .map(\.element)

        let runningApps: [DockTileSnapshot] = orderedRunning.compactMap { app in
            let u = app.bundleURL.map(canonicalDockFileURL)
            if let u, persistentURLs.contains(u) { return nil }
            // Deduplicate translocated / iOS-on-Mac `/Wrapper/` mounts whose persistent Dock entry
            // points to `/Applications/<App>.app`, while preserving distinct non-persistent app builds.
            if u != targetCanonical,
               isTranslocatedOrWrapperMount(u),
               let bid = app.bundleIdentifier,
               persistentBundleIDs.contains(bid) {
                return nil
            }
            return DockTileSnapshot(url: u,
                                    bundleIdentifier: app.bundleIdentifier,
                                    label: app.localizedName ?? "",
                                    isRunning: true)
        }
        let recentTiles = rApps.map { parseTile($0, running: false) }
        return resolveSlotCenter(bundleURL: targetCanonical,
                                 appName: appName,
                                 persistentTiles: persistentTiles,
                                 nonPersistentRunningTiles: runningApps,
                                 recentTiles: recentTiles,
                                 othersCount: pOthers.count,
                                 screen: screen,
                                 visible: visible,
                                 configuration: configuration,
                                 cursorPoint: cursorPoint)
    }

    /// Pure deterministic slot-center & live magnification physics resolver.
    static func resolveSlotCenter(bundleURL: URL,
                                  appName: String = "OVIA",
                                  persistentTiles: [DockTileSnapshot],
                                  nonPersistentRunningTiles: [DockTileSnapshot],
                                  recentTiles: [DockTileSnapshot] = [],
                                  othersCount: Int = 1,
                                  screen: CGRect,
                                  visible: CGRect,
                                  configuration: DockConfiguration,
                                  cursorPoint: CGPoint? = nil) -> CGPoint? {
        struct IndexedSlot {
            let tile: DockTileSnapshot
            let dividersBefore: Int
        }

        let targetURL = canonicalDockFileURL(bundleURL)
        let finderURL = canonicalDockFileURL(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        var slots: [IndexedSlot] = [
            IndexedSlot(tile: DockTileSnapshot(url: finderURL, bundleIdentifier: "com.apple.finder", label: "Finder", isRunning: true),
                        dividersBefore: 0)
        ]
        var knownURLs: Set<URL> = [finderURL]
        var persistentBundleIDs: Set<String> = ["com.apple.finder"]
        for tile in persistentTiles {
            let cu = tile.url.map(canonicalDockFileURL)
            if let cu { knownURLs.insert(cu) }
            if let bid = tile.bundleIdentifier { persistentBundleIDs.insert(bid) }
            slots.append(IndexedSlot(tile: DockTileSnapshot(url: cu, bundleIdentifier: tile.bundleIdentifier, label: tile.label, isRunning: tile.isRunning),
                                     dividersBefore: 0))
        }
        for tile in nonPersistentRunningTiles {
            let cu = tile.url.map(canonicalDockFileURL)
            if let cu, knownURLs.contains(cu) { continue }
            if cu != targetURL,
               isTranslocatedOrWrapperMount(cu),
               let bid = tile.bundleIdentifier,
               persistentBundleIDs.contains(bid) {
                continue
            }
            if let cu { knownURLs.insert(cu) }
            slots.append(IndexedSlot(tile: DockTileSnapshot(url: cu, bundleIdentifier: tile.bundleIdentifier, label: tile.label, isRunning: tile.isRunning),
                                     dividersBefore: 0))
        }

        var totalDividers = 0
        var addedRecents = 0
        for tile in recentTiles {
            if let u = tile.url, knownURLs.contains(u) { continue }
            if addedRecents == 0 { totalDividers += 1 }
            addedRecents += 1
            slots.append(IndexedSlot(tile: tile, dividersBefore: totalDividers))
        }

        // Trailing divider before stacks/folders + Trash
        totalDividers += 1
        let totalTiles = slots.count + max(0, othersCount) + 1

        let candidates = Set([appName.lowercased(), "ovia", targetURL.deletingPathExtension().lastPathComponent.lowercased()])
        // Priority 1: Exact canonical URL match; Priority 2: Running name match; Priority 3: Any name match
        let matchedIndex = slots.firstIndex(where: { $0.tile.url == targetURL })
            ?? slots.firstIndex(where: { candidates.contains($0.tile.label.lowercased()) && $0.tile.isRunning })
            ?? slots.firstIndex(where: { candidates.contains($0.tile.label.lowercased()) })
        guard let idx = matchedIndex else { return nil }

        let baseTile = configuration.tileSize
        let rawPitch = baseTile + 2.0
        let rawDivider: CGFloat = 18.0
        let rawTotal = CGFloat(totalTiles) * rawPitch + CGFloat(totalDividers) * rawDivider
        let inMagBand: Bool = {
            guard configuration.magnificationEnabled, configuration.largeSize > baseTile,
                  let cursor = cursorPoint else { return false }
            return isPointInDockBand(cursor, screen: screen, visible: visible, configuration: configuration)
        }()

        func dividersBefore(_ k: Int) -> Int {
            k < slots.count ? slots[k].dividersBefore : totalDividers
        }

        switch configuration.orientation {
        case .bottom:
            let maxSpan = max(160, screen.width - 24)
            let scale = min(1.0, maxSpan / max(1, rawTotal))
            let pitch = rawPitch * scale
            let divW = rawDivider * scale
            let totalSpan = rawTotal * scale
            let startX = screen.midX - totalSpan * 0.5
            func slotX(_ k: Int) -> CGFloat {
                startX + (CGFloat(k) + 0.5) * pitch + CGFloat(dividersBefore(k)) * divW
            }
            var x = slotX(idx)
            if inMagBand, let cursor = cursorPoint {
                var extraLeft: CGFloat = 0
                var extraRight: CGFloat = 0
                for k in 0..<totalTiles where k != idx {
                    let ex = (configuration.magnifiedExtent(distanceFromCursor: abs(slotX(k) - cursor.x)) - baseTile) * scale
                    if k < idx { extraLeft += ex } else { extraRight += ex }
                }
                x += (extraLeft - extraRight) * 0.5
            }
            let y = screen.minY + 8 + baseTile * 0.5
            return CGPoint(x: min(max(x, screen.minX + baseTile * 0.5), screen.maxX - baseTile * 0.5), y: y)

        case .left:
            let maxSpan = max(160, visible.height - 24)
            let scale = min(1.0, maxSpan / max(1, rawTotal))
            let pitch = rawPitch * scale
            let divH = rawDivider * scale
            let totalSpan = rawTotal * scale
            let topY = visible.midY + totalSpan * 0.5
            func slotY(_ k: Int) -> CGFloat {
                topY - (CGFloat(k) + 0.5) * pitch - CGFloat(dividersBefore(k)) * divH
            }
            var y = slotY(idx)
            if inMagBand, let cursor = cursorPoint {
                var extraAbove: CGFloat = 0
                var extraBelow: CGFloat = 0
                for k in 0..<totalTiles where k != idx {
                    let ex = (configuration.magnifiedExtent(distanceFromCursor: abs(slotY(k) - cursor.y)) - baseTile) * scale
                    if k < idx { extraAbove += ex } else { extraBelow += ex }
                }
                y += (extraBelow - extraAbove) * 0.5
            }
            let x = screen.minX + 8 + baseTile * 0.5
            return CGPoint(x: x, y: min(max(y, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5))

        case .right:
            let maxSpan = max(160, visible.height - 24)
            let scale = min(1.0, maxSpan / max(1, rawTotal))
            let pitch = rawPitch * scale
            let divH = rawDivider * scale
            let totalSpan = rawTotal * scale
            let topY = visible.midY + totalSpan * 0.5
            func slotY(_ k: Int) -> CGFloat {
                topY - (CGFloat(k) + 0.5) * pitch - CGFloat(dividersBefore(k)) * divH
            }
            var y = slotY(idx)
            if inMagBand, let cursor = cursorPoint {
                var extraAbove: CGFloat = 0
                var extraBelow: CGFloat = 0
                for k in 0..<totalTiles where k != idx {
                    let ex = (configuration.magnifiedExtent(distanceFromCursor: abs(slotY(k) - cursor.y)) - baseTile) * scale
                    if k < idx { extraAbove += ex } else { extraBelow += ex }
                }
                y += (extraBelow - extraAbove) * 0.5
            }
            let x = screen.maxX - 8 - baseTile * 0.5
            return CGPoint(x: x, y: min(max(y, screen.minY + baseTile * 0.5), screen.maxY - baseTile * 0.5))
        }
    }
}
