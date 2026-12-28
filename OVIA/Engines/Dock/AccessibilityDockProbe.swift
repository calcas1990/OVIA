import AppKit
import ApplicationServices

/// Strictly passive Accessibility probe for the system Dock.
/// NEVER calls `AXIsProcessTrustedWithOptions` and NEVER prompts the user for permissions.
@MainActor
final class AccessibilityDockProbe {
    static var isAlreadyGranted: Bool {
        AXIsProcessTrusted()
    }

    struct RawItem {
        let appKitRect: CGRect
        let liveCenter: CGPoint
        let maxNeighborFacingEdge: CGFloat
        let side: DockSide
        let screen: NSScreen
        let matchedByExactURL: Bool
    }

    private var cachedMatch: MatchResult?
    private var cachedBundleURL: URL?

    func invalidateCache() {
        cachedMatch = nil
        cachedBundleURL = nil
    }

    /// Reads the live magnified Dock frame of the running OVIA bundle at 60fps without lag.
    /// Caches the matched `AXUIElement` per presentation (invalidated on open and app launch/quit)
    /// while prioritizing exact canonical `bundleURL` matching when multiple OVIA icons exist.
    func locateOVIA(configuration: DockConfiguration,
                    bundleURL: URL = Bundle.main.bundleURL) -> RawItem? {
        guard Self.isAlreadyGranted else { return nil }
        let canonicalTarget = Self.resolvedCanonicalURL(bundleURL)
        if cachedMatch == nil || cachedBundleURL != canonicalTarget {
            cachedMatch = Self.findBestTarget(bundleURL: canonicalTarget)
            cachedBundleURL = canonicalTarget
        }
        var activeMatch = cachedMatch
        var resolvedRect = activeMatch.flatMap { Self.frame(of: $0.element) }
        if resolvedRect == nil {
            activeMatch = Self.findBestTarget(bundleURL: canonicalTarget)
            cachedMatch = activeMatch
            resolvedRect = activeMatch.flatMap { Self.frame(of: $0.element) }
        }
        guard let match = activeMatch, let rect = resolvedRect else {
            return nil
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        func appKit(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        let icon = appKit(rect)
        let rawCenter = CGPoint(x: icon.midX, y: icon.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(rawCenter) }) ?? NSScreen.main else {
            return nil
        }

        let rects = [icon] + match.neighbors.compactMap { Self.frame(of: $0) }.map(appKit)
            .filter { screen.frame.intersects($0) }
        let obstacle: CGFloat
        switch configuration.orientation {
        case .bottom: obstacle = rects.map(\.maxY).max() ?? icon.maxY
        case .left: obstacle = rects.map(\.maxX).max() ?? icon.maxX
        case .right: obstacle = rects.map(\.minX).min() ?? icon.minX
        }
        return RawItem(appKitRect: icon,
                       liveCenter: rawCenter,
                       maxNeighborFacingEdge: obstacle,
                       side: configuration.orientation,
                       screen: screen,
                       matchedByExactURL: match.exactURL)
    }

    private struct MatchResult {
        let element: AXUIElement
        let neighbors: [AXUIElement]
        let exactURL: Bool
    }

    private static func resolvedCanonicalURL(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func extractItemURL(_ item: AXUIElement) -> URL? {
        var urlRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlRef) == .success,
              let urlRef else { return nil }
        if let url = urlRef as? URL {
            return resolvedCanonicalURL(url)
        }
        if let str = urlRef as? String {
            if let parsed = URL(string: str), parsed.isFileURL {
                return resolvedCanonicalURL(parsed)
            }
            return resolvedCanonicalURL(URL(fileURLWithPath: str))
        }
        return nil
    }

    private static func isItemRunning(_ item: AXUIElement) -> Bool {
        var runRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, "AXIsApplicationRunning" as CFString, &runRef) == .success else {
            return false
        }
        return (runRef as? Bool) ?? ((runRef as? NSNumber)?.boolValue ?? false)
    }

    private static func findBestTarget(bundleURL: URL) -> MatchResult? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        func children(of element: AXUIElement) -> [AXUIElement] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success else { return [] }
            return ref as? [AXUIElement] ?? []
        }
        let targetURL = resolvedCanonicalURL(bundleURL)
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "OVIA"
        let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? name
        let candidates = Set(["ovia", name.lowercased(), displayName.lowercased(),
                              targetURL.deletingPathExtension().lastPathComponent.lowercased()])

        var runningNameFallback: MatchResult?
        var anyNameFallback: MatchResult?

        for list in children(of: AXUIElementCreateApplication(dock.processIdentifier)) {
            let items = children(of: list)
            for (index, item) in items.enumerated() {
                let neighbors = [index - 1, index + 1].compactMap { items.indices.contains($0) ? items[$0] : nil }
                // Priority 1: Exact canonical bundle URL match (resolving `/tmp` -> `/private/tmp` symlinks).
                if let itemURL = extractItemURL(item), itemURL == targetURL {
                    return MatchResult(element: item, neighbors: neighbors, exactURL: true)
                }
                // Priority 2 & 3: Fallback by title (preferring running tile) ONLY when no URL matches.
                var titleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = titleRef as? String,
                   candidates.contains(title.lowercased()) {
                    let candidate = MatchResult(element: item, neighbors: neighbors, exactURL: false)
                    if isItemRunning(item) {
                        if runningNameFallback == nil { runningNameFallback = candidate }
                    } else if anyNameFallback == nil {
                        anyNameFallback = candidate
                    }
                }
            }
        }
        return runningNameFallback ?? anyNameFallback
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }
}
