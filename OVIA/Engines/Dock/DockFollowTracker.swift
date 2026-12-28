import AppKit

/// Event-driven live Dock anchor tracker active ONLY while the Expanded Mode panel is visible.
/// Tracks OVIA's live horizontal Dock center at 60fps when the user moves the pointer across a
/// magnified Dock (so the bottom pointer arrow glides smoothly left/right while the bubble body
/// stays calm and the perpendicular vertical baseline stays 100% locked), and releases all monitors
/// immediately when dismissed (0.0% idle CPU).
@MainActor
final class DockFollowTracker {
    /// `(placement, source, exitedDockBand)`
    var onUpdate: ((QuickPanelPlacement, DockAnchorSource) -> Void)?
    var onDockBandTransition: ((Bool) -> Void)?
    /// Optional deterministic override for unit tests simulating live OVIA Dock icon movement.
    var testAnchorOverride: ((NSScreen, DockConfiguration) -> DockAnchor?)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pendingDispatch: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var probe: AccessibilityDockProbe?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var active = false

    private var configuration = DockConfiguration.readCurrent()
    private var targetScreen: NSScreen?
    private var dockClickHint: CGPoint?
    private var panelSize = CGSize.zero
    private var lastPlacement: QuickPanelPlacement?
    private var lastAxisOrigin: CGFloat?
    private var lastUpdateTime: TimeInterval = 0
    private var wasInDockBand = false

    func start(screen: NSScreen,
               dockClickHint: CGPoint?,
               panelSize: CGSize) -> (QuickPanelPlacement, DockAnchorSource) {
        stop()
        configuration = DockConfiguration.readCurrent()
        targetScreen = screen
        self.dockClickHint = dockClickHint
        self.panelSize = panelSize
        active = true
        if AccessibilityDockProbe.isAlreadyGranted {
            let p = AccessibilityDockProbe()
            p.invalidateCache()
            probe = p
        }

        let cursor = NSEvent.mouseLocation
        wasInDockBand = QuickPanelPositioner.isPointInDockBand(cursor,
                                                               screen: screen.frame,
                                                               visible: screen.visibleFrame,
                                                               configuration: configuration)
        let (anchor, _) = resolveLiveAnchor(screen: screen, dockClickHint: dockClickHint, cursorPoint: cursor)
        let placement = QuickPanelPositioner.resolve(anchor: anchor, size: panelSize)
        lastPlacement = placement
        lastAxisOrigin = anchor.side == .bottom ? placement.frame.minX : placement.frame.minY

        // Event-driven 60fps pointer tracking while visible (0% CPU when mouse is idle or panel hidden).
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] _ in
            Task { @MainActor in self?.scheduleSample() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.scheduleSample()
            return event
        }

        // Event-driven horizontal re-sync when apps launch or quit (shifting Dock slots laterally).
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            let tok = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.probe?.invalidateCache()
                    self?.lastAxisOrigin = nil
                    self?.scheduleTrailingSettle(delay: 0.22)
                }
            }
            workspaceTokens.append(tok)
        }
        scheduleTrailingSettle(delay: 0.26)

        return (placement, anchor.source)
    }

    func updatePanelSize(_ size: CGSize) -> QuickPanelPlacement? {
        guard active, let screen = targetScreen ?? NSScreen.main else { return nil }
        configuration = DockConfiguration.readCurrent()
        panelSize = size
        let (anchor, _) = resolveLiveAnchor(screen: screen, dockClickHint: nil, cursorPoint: NSEvent.mouseLocation)
        var placement = QuickPanelPositioner.resolve(anchor: anchor, size: size)
        if let prev = lastPlacement, prev.side == placement.side {
            var lockedFrame = placement.frame
            switch placement.side {
            case .bottom: lockedFrame.origin.y = prev.frame.minY
            case .left, .right: lockedFrame.origin.x = prev.frame.minX
            }
            placement = QuickPanelPlacement(side: placement.side,
                                            frame: lockedFrame,
                                            tipOffset: placement.tipOffset,
                                            clearance: placement.clearance)
        }
        lastPlacement = placement
        lastAxisOrigin = anchor.side == .bottom ? placement.frame.minX : placement.frame.minY
        return placement
    }

    /// Deterministic evaluation for unit tests sweeping a synthetic cursor across the Dock.
    func evaluate(cursorPoint: CGPoint,
                  bundleURL: URL = Bundle.main.bundleURL) -> (QuickPanelPlacement, DockAnchorSource) {
        let screen = targetScreen ?? NSScreen.main ?? NSScreen.screens[0]
        let (anchor, source) = resolveLiveAnchor(screen: screen,
                                                 dockClickHint: nil,
                                                 bundleURL: bundleURL,
                                                 cursorPoint: cursorPoint)
        var next = QuickPanelPositioner.resolve(anchor: anchor,
                                                size: panelSize,
                                                stabilizedAxisOrigin: lastAxisOrigin)
        if let prev = lastPlacement, prev.side == next.side {
            var lockedFrame = next.frame
            switch next.side {
            case .bottom: lockedFrame.origin.y = prev.frame.minY
            case .left, .right: lockedFrame.origin.x = prev.frame.minX
            }
            next = QuickPanelPlacement(side: next.side,
                                       frame: lockedFrame,
                                       tipOffset: next.tipOffset,
                                       clearance: next.clearance)
        }
        return (next, source)
    }

    /// Fresh anchor lookup used by both live presentation and Expanded Organize Mode.
    func resolveLiveAnchor(screen: NSScreen,
                           dockClickHint: CGPoint? = nil,
                           bundleURL: URL = Bundle.main.bundleURL,
                           cursorPoint: CGPoint = NSEvent.mouseLocation) -> (DockAnchor, DockAnchorSource) {
        let cfg = DockConfiguration.readCurrent()
        configuration = cfg
        if let custom = testAnchorOverride?(screen, cfg) {
            return (custom, custom.source)
        }

        let liveProbe = probe ?? (AccessibilityDockProbe.isAlreadyGranted ? AccessibilityDockProbe() : nil)
        if let raw = liveProbe?.locateOVIA(configuration: cfg, bundleURL: bundleURL) {
            let s = raw.screen
            let staticThickness = max(
                raw.side == .bottom ? s.visibleFrame.minY - s.frame.minY :
                raw.side == .left ? s.visibleFrame.minX - s.frame.minX :
                s.frame.maxX - s.visibleFrame.maxX,
                cfg.estimatedBaseThickness
            )
            let anchor = DockAnchor(
                screenFrame: s.frame,
                visibleFrame: s.visibleFrame,
                side: raw.side,
                baseCenter: raw.liveCenter,
                currentCenter: raw.liveCenter,
                currentIconRect: raw.appKitRect,
                obstacleEdge: raw.maxNeighborFacingEdge,
                dockThickness: staticThickness,
                source: .accessibilityExact
            )
            return (anchor, .accessibilityExact)
        }

        let staticSlotCenter = QuickPanelPositioner.estimateDockSlotCenter(
            bundleURL: bundleURL,
            screen: screen.frame,
            visible: screen.visibleFrame,
            configuration: cfg,
            cursorPoint: nil
        )
        let liveSlotCenter = QuickPanelPositioner.estimateDockSlotCenter(
            bundleURL: bundleURL,
            screen: screen.frame,
            visible: screen.visibleFrame,
            configuration: cfg,
            cursorPoint: cursorPoint
        )
        let validDockClick: CGPoint? = {
            guard let pt = dockClickHint,
                  QuickPanelPositioner.isPointInDockBand(pt, screen: screen.frame, visible: screen.visibleFrame, configuration: cfg) else {
                return nil
            }
            return pt
        }()

        if let liveSlotCenter, let staticSlotCenter {
            let useClickFallback: Bool = {
                guard let click = validDockClick else { return false }
                let pitch = cfg.tileSize + 2
                let axisDelta = cfg.orientation == .bottom ? abs(click.x - staticSlotCenter.x) : abs(click.y - staticSlotCenter.y)
                return axisDelta > pitch * 1.6
            }()
            if !useClickFallback {
                // `liveSlotCenter` already incorporates exact per-slot asymmetric magnification shift;
                // pass `cursorPoint: liveSlotCenter` so `estimatedAnchor` does not double-apply shift.
                let estimated = QuickPanelPositioner.estimatedAnchor(
                    screen: screen.frame,
                    visible: screen.visibleFrame,
                    triggerPoint: liveSlotCenter,
                    cursorPoint: liveSlotCenter,
                    configuration: cfg
                )
                return (estimated, .dockModelEstimated)
            }
        }

        let fallbackBase: CGPoint
        if let click = validDockClick {
            fallbackBase = click
        } else {
            switch cfg.orientation {
            case .bottom: fallbackBase = CGPoint(x: screen.visibleFrame.midX, y: screen.frame.minY + 24)
            case .left: fallbackBase = CGPoint(x: screen.frame.minX + 24, y: screen.visibleFrame.midY)
            case .right: fallbackBase = CGPoint(x: screen.frame.maxX - 24, y: screen.visibleFrame.midY)
            }
        }
        let estimated = QuickPanelPositioner.estimatedAnchor(
            screen: screen.frame,
            visible: screen.visibleFrame,
            triggerPoint: fallbackBase,
            cursorPoint: cursorPoint,
            configuration: cfg
        )
        return (estimated, .dockModelEstimated)
    }

    private func scheduleSample() {
        guard active else { return }
        scheduleTrailingSettle(delay: 0.28)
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

    private func scheduleTrailingSettle(delay: TimeInterval) {
        guard active else { return }
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            self.settleWork = nil
            self.performSample()
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func performSample() {
        guard active, let screen = targetScreen ?? NSScreen.main else { return }
        let cursor = NSEvent.mouseLocation
        let inBand = QuickPanelPositioner.isPointInDockBand(cursor,
                                                            screen: screen.frame,
                                                            visible: screen.visibleFrame,
                                                            configuration: configuration)
        let exitedBand = wasInDockBand && !inBand
        wasInDockBand = inBand

        let (anchor, _) = resolveLiveAnchor(screen: screen, dockClickHint: nil, cursorPoint: cursor)
        var next = QuickPanelPositioner.resolve(anchor: anchor,
                                                size: panelSize,
                                                stabilizedAxisOrigin: lastAxisOrigin)
        // Strictly preserve the locked perpendicular baseline (`minY` for bottom, `minX` for left/right).
        if let prev = lastPlacement, prev.side == next.side {
            var lockedFrame = next.frame
            switch next.side {
            case .bottom: lockedFrame.origin.y = prev.frame.minY
            case .left, .right: lockedFrame.origin.x = prev.frame.minX
            }
            next = QuickPanelPlacement(side: next.side,
                                       frame: lockedFrame,
                                       tipOffset: next.tipOffset,
                                       clearance: next.clearance)
        }
        if let prev = lastPlacement,
           abs(next.frame.minX - prev.frame.minX) < 0.5,
           abs(next.frame.minY - prev.frame.minY) < 0.5,
           abs(next.tipOffset - prev.tipOffset) < 0.5 {
            return
        }
        lastPlacement = next
        lastAxisOrigin = anchor.side == .bottom ? next.frame.minX : next.frame.minY
        if exitedBand {
            onDockBandTransition?(false)
        }
        onUpdate?(next, anchor.source)
    }

    func stop() {
        active = false
        pendingDispatch?.cancel()
        pendingDispatch = nil
        settleWork?.cancel()
        settleWork = nil
        probe?.invalidateCache()
        probe = nil
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        for tok in workspaceTokens {
            NSWorkspace.shared.notificationCenter.removeObserver(tok)
        }
        workspaceTokens.removeAll()
        targetScreen = nil
        dockClickHint = nil
        lastPlacement = nil
        lastAxisOrigin = nil
        wasInDockBand = false
    }
}
