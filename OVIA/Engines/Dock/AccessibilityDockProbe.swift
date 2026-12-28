import AppKit
import ApplicationServices

/// Strictly passive Accessibility probe for the system Dock.
/// NEVER calls `AXIsProcessTrustedWithOptions` and NEVER prompts the user for permissions.
@MainActor
final class AccessibilityDockProbe {
    private var target: AXUIElement?
    private var didSearch = false
    private var neighbors: [AXUIElement] = []

    static var isAlreadyGranted: Bool {
        AXIsProcessTrusted()
    }

    struct RawItem {
        let appKitRect: CGRect
        let maxNeighborFacingEdge: CGFloat
        let side: DockSide
        let screen: NSScreen
    }

    // Resolve the tile once per presentation. Reading every Dock item's title and
    // geometry on every pointer event can lag behind the Dock animation.
    func locateOVIA(configuration: DockConfiguration) -> RawItem? {
        guard Self.isAlreadyGranted else { return nil }
        if !didSearch {
            didSearch = true
            findTarget()
        }
        guard let target, let rect = Self.frame(of: target) else {
            if self.target != nil {
                self.target = nil
                neighbors = []
                didSearch = false
            }
            return nil
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        func appKit(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        let icon = appKit(rect)
        let center = CGPoint(x: icon.midX, y: icon.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else { return nil }
        let rects = [icon] + neighbors.compactMap { Self.frame(of: $0) }.map(appKit)
            .filter { screen.frame.intersects($0) }
        let obstacle: CGFloat
        switch configuration.orientation {
        case .bottom: obstacle = rects.map(\.maxY).max() ?? icon.maxY
        case .left: obstacle = rects.map(\.maxX).max() ?? icon.maxX
        case .right: obstacle = rects.map(\.minX).min() ?? icon.minX
        }
        return RawItem(appKitRect: icon, maxNeighborFacingEdge: obstacle,
                       side: configuration.orientation, screen: screen)
    }

    private func findTarget() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        func children(of element: AXUIElement) -> [AXUIElement] {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success else { return [] }
            return ref as? [AXUIElement] ?? []
        }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "OVIA"
        let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? name
        let candidates = Set(["OVIA", name, displayName].map { $0.lowercased() })
        for list in children(of: AXUIElementCreateApplication(dock.processIdentifier)) {
            let items = children(of: list)
            for (index, item) in items.enumerated() {
                var titleRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef) == .success,
                      let title = titleRef as? String, candidates.contains(title.lowercased()) else { continue }
                var urlRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlRef) == .success,
                   let url = urlRef as? URL, url.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL { continue }
                target = item
                neighbors = [index - 1, index + 1].compactMap { items.indices.contains($0) ? items[$0] : nil }
                return
            }
        }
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
