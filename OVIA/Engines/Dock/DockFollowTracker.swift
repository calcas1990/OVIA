import AppKit

/// Event-driven Dock anchor tracker active ONLY while the Expanded Mode panel is visible.
/// Stops and releases all monitors immediately when the panel hides.
@MainActor
final class DockFollowTracker {
    var onUpdate: ((QuickPanelPlacement, DockAnchorSource) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pendingDispatch: DispatchWorkItem?
    private var settleDispatch: DispatchWorkItem?
    private var probe: AccessibilityDockProbe?
    private var active = false

    private var configuration = DockConfiguration.readCurrent()
    private var targetScreenFrame = CGRect.zero
    private var targetVisibleFrame = CGRect.zero
    private var triggerPoint = CGPoint.zero
    private var panelSize = CGSize.zero
    private var lastPlacement: QuickPanelPlacement?
    private var lastAxisOrigin: CGFloat?
    private var lastUpdateTime: TimeInterval = 0

    func start(screen: NSScreen,
               triggerPoint: CGPoint,
               panelSize: CGSize) -> (QuickPanelPlacement, DockAnchorSource) {
        stop()
        configuration = DockConfiguration.readCurrent()
        targetScreenFrame = screen.frame
        targetVisibleFrame = screen.visibleFrame
        self.triggerPoint = triggerPoint
        self.panelSize = panelSize
        active = true
        if AccessibilityDockProbe.isAlreadyGranted { probe = AccessibilityDockProbe() }

        let (anchor, _) = currentAnchor(cursorPoint: NSEvent.mouseLocation)
        let placement = QuickPanelPositioner.resolve(anchor: anchor, size: panelSize)
        lastPlacement = placement
        lastAxisOrigin = anchor.side == .bottom ? placement.frame.minX : placement.frame.minY

        sampleAfterDockAnimation()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            Task { @MainActor in self?.scheduleSample() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.scheduleSample()
            return event
        }
        return (placement, anchor.source)
    }

    func updatePanelSize(_ size: CGSize) -> QuickPanelPlacement? {
        guard active else { return nil }
        panelSize = size
        let (anchor, _) = currentAnchor(cursorPoint: NSEvent.mouseLocation)
        let placement = QuickPanelPositioner.resolve(anchor: anchor, size: size)
        lastPlacement = placement
        lastAxisOrigin = anchor.side == .bottom ? placement.frame.minX : placement.frame.minY
        return placement
    }

    func stop() {
        active = false
        pendingDispatch?.cancel()
        pendingDispatch = nil
        settleDispatch?.cancel()
        settleDispatch = nil
        probe = nil
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        lastPlacement = nil
        lastAxisOrigin = nil
    }

    /// Manually evaluates a synthetic cursor position (used by verification/tests).
    func evaluate(cursorPoint: CGPoint) -> (QuickPanelPlacement, DockAnchorSource) {
        let (anchor, _) = currentAnchor(cursorPoint: cursorPoint)
        let placement = QuickPanelPositioner.resolve(
            anchor: anchor,
            size: panelSize,
            stabilizedAxisOrigin: lastAxisOrigin
        )
        return (placement, anchor.source)
    }

    private func scheduleSample() {
        guard active else { return }
        sampleAfterDockAnimation()
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastUpdateTime
        if elapsed >= 0.016 {
            lastUpdateTime = now
            performSample()
        } else if pendingDispatch == nil {
            let delay = max(0.004, 0.016 - elapsed)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.active else { return }
                self.pendingDispatch = nil
                self.lastUpdateTime = ProcessInfo.processInfo.systemUptime
                self.performSample()
            }
            pendingDispatch = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    // Dock tiles keep moving after the final mouse event. Take one trailing
    // measurement when that animation settles, never poll while idle.
    private func sampleAfterDockAnimation() {
        guard probe != nil else { return }
        settleDispatch?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            self.settleDispatch = nil
            self.performSample()
        }
        settleDispatch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    private func performSample() {
        guard active else { return }
        let (anchor, _) = currentAnchor(cursorPoint: NSEvent.mouseLocation)
        let next = QuickPanelPositioner.resolve(
            anchor: anchor,
            size: panelSize,
            stabilizedAxisOrigin: lastAxisOrigin
        )
        if let prev = lastPlacement,
           abs(next.frame.minX - prev.frame.minX) < 0.5,
           abs(next.frame.minY - prev.frame.minY) < 0.5,
           abs(next.tipOffset - prev.tipOffset) < 0.5 {
            return
        }
        lastPlacement = next
        lastAxisOrigin = anchor.side == .bottom ? next.frame.minX : next.frame.minY
        onUpdate?(next, anchor.source)
    }

    private func currentAnchor(cursorPoint: CGPoint) -> (DockAnchor, DockAnchorSource) {
        // Passive AX probe — only runs if the user already granted Accessibility externally.
        if let raw = probe?.locateOVIA(configuration: configuration) {
            let anchor = DockAnchor(
                screenFrame: raw.screen.frame,
                visibleFrame: raw.screen.visibleFrame,
                side: raw.side,
                baseCenter: CGPoint(x: raw.appKitRect.midX, y: raw.appKitRect.midY),
                currentCenter: CGPoint(x: raw.appKitRect.midX, y: raw.appKitRect.midY),
                currentIconRect: raw.appKitRect,
                obstacleEdge: raw.maxNeighborFacingEdge,
                dockThickness: max(
                    raw.side == .bottom ? raw.screen.visibleFrame.minY - raw.screen.frame.minY :
                    raw.side == .left ? raw.screen.visibleFrame.minX - raw.screen.frame.minX :
                    raw.screen.frame.maxX - raw.screen.visibleFrame.maxX,
                    configuration.estimatedBaseThickness
                ),
                source: .accessibilityExact
            )
            return (anchor, .accessibilityExact)
        }

        let estimated = QuickPanelPositioner.estimatedAnchor(
            screen: targetScreenFrame,
            visible: targetVisibleFrame,
            triggerPoint: triggerPoint,
            cursorPoint: cursorPoint,
            configuration: configuration
        )
        return (estimated, .dockModelEstimated)
    }
}
