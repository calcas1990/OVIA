import SwiftUI
import Combine

enum PresentationState: Equatable {
    case hidden
    case presenting
    case visible
    case dismissing
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    var s: Session!
    var main: NSWindow?
    private var parked: NSWindow?
    private var releaseWindow: DispatchWorkItem?
    var library: NSWindow?
    var settings: NSWindow?
    var status: NSStatusItem?
    var keyMonitor: Any?
    var outsideClickMonitor: Any?
    var dismissToken = 0
    var presentToken = 0
    var presentation: PresentationState = .hidden
    var transitioning = false
    var registrar = ShortcutRegistrar()
    var dockTracker = DockFollowTracker()
    let trackpadGesture = TrackpadGestureEngine()
    var tokens = Set<AnyCancellable>()
    var searchField: NSTextField?
    var lastBlur = Date.distantPast
    var launchedAt: TimeInterval = 0
    var lastLaunchMode: Mode?
    var testing: Bool { NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !testing else { return }
        launchedAt = ProcessInfo.processInfo.systemUptime
        let login = LoginSwitch.launchedAtLogin
        #if DEBUG
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("OVIA-Debug-Data")
        #else
        let base = URL.applicationSupportDirectory.appendingPathComponent("OVIA")
        #endif
        let directory = ProcessInfo.processInfo.environment["OVIA_DATA"].map { URL(fileURLWithPath: $0) } ?? base
        s = Session(directory: directory)
        s.host = self
        s.start()
        setupCommands()
        lastLaunchMode = s.prefs.launchMode
        s.$state.map(\.preferences).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.configure()
        }.store(in: &tokens)
        s.$state.map { ($0.active.columns, $0.active.rows) }
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let glass = self.main as? GlassWindow else { return }
                glass.minSize = self.currentMinWindowSize()
            }.store(in: &tokens)
        s.$state.map(\.panel).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.resizePanel()
        }.store(in: &tokens)
        s.$state.map { $0.draft?.quick == true ? $0.draft?.layout : nil }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] layout in
            guard layout != nil else { return }
            self?.resizePanel()
        }.store(in: &tokens)
        s.$issue.compactMap { $0 }.receive(on: DispatchQueue.main).sink { [weak self] message in
            self?.s.issue = nil
            self?.inform(message)
        }.store(in: &tokens)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.repairFrames()
        }.store(in: &tokens)
        configure()
        if !login || s.prefs.showAtLogin {
            if s.editing {
                resume()
            } else if s.state.awaitingInitialLayout {
                // Reconcile and persist before constructing the first grid.
                s.index.$ready.filter { $0 }.prefix(1).receive(on: DispatchQueue.main).sink { [weak self] _ in
                    guard let self, self.main == nil, self.settings == nil else { return }
                    self.show(self.s.prefs.launchMode)
                }.store(in: &tokens)
            } else {
                show(s.prefs.launchMode)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let s else { return false }
        if s.editing { foreground(); return false }
        let now = ProcessInfo.processInfo.systemUptime
        if launchedAt > 0 && now - launchedAt < 0.28 { return false }
        if Date().timeIntervalSince(lastBlur) < 0.22 { return false }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? Windows.display
        let cfg = DockConfiguration.readCurrent()
        let dockHint = QuickPanelPositioner.isPointInDockBand(mouse,
                                                              screen: screen.frame,
                                                              visible: screen.visibleFrame,
                                                              configuration: cfg) ? mouse : nil
        toggleActiveMode(dockClickHint: dockHint)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let s, !s.loadFailed else {
            removeOutsideClickMonitor()
            trackpadGesture.setEnabled(false)
            return .terminateNow
        }
        remember()
        if s.flush() {
            removeOutsideClickMonitor()
            trackpadGesture.setEnabled(false)
            return .terminateNow
        }
        let quit = confirm(tr("Save failed. Quit without saving?"), confirmTitle: tr("Quit Without Saving"))
        if quit {
            removeOutsideClickMonitor()
            trackpadGesture.setEnabled(false)
        }
        return quit ? .terminateNow : .terminateCancel
    }

    func menuDidClose(_ menu: NSMenu) {
        if status?.menu === menu {
            status?.menu = nil
        }
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let key = menuItem.representedObject as? String, key == "refreshApps" {
            return s?.isRefreshingApps != true
        }
        return true
    }

    func configure() {
        let p = s.prefs
        setLanguage(p.language)
        settings?.title = tr("Settings")
        library?.title = tr("Unorganized")
        if s.editing { main?.title = tr("Organize") }
        NSApp.appearance = p.appearance == 0 ? nil : NSAppearance(named: p.appearance == 1 ? .aqua : .darkAqua)
        if p.status && status == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = OVIAIcon.templateImage(.brandMark, size: 17)
            item.button?.imagePosition = .imageOnly
            item.button?.toolTip = "OVIA"
            item.button?.target = self
            item.button?.action = #selector(statusClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            status = item
        }
        if !p.status, let item = status { NSStatusBar.system.removeStatusItem(item); status = nil }
        if !testing {
            trackpadGesture.setEnabled(p.trackpadPinchGesture)
        }
        let policy: NSApplication.ActivationPolicy = p.dock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if s.mode == .window && !s.editing { main?.level = p.floating ? .floating : .normal }
        if let glass = main as? GlassWindow {
            glass.syncAppearanceFromApp()
            glass.updateGlassAppearance(material: p.material, tintOpacity: p.opacity)
            glass.minSize = currentMinWindowSize()
        }
        if let glassLib = library as? GlassWindow {
            glassLib.syncAppearanceFromApp()
            glassLib.updateGlassAppearance(material: p.material, tintOpacity: p.opacity)
        }
        registrar.apply(p.shortcuts)
        menus()
        resizePanel()

        // Seamlessly switch presentation when the user changes launch mode in Settings.
        if let previousMode = lastLaunchMode, previousMode != p.launchMode {
            lastLaunchMode = p.launchMode
            if !s.editing && (presentation == .visible || presentation == .presenting) {
                show(p.launchMode)
            } else if parked != nil {
                closeSurfaces()
            }
        } else {
            lastLaunchMode = p.launchMode
        }
    }

    /// Single unified entry point for Dock click, status bar click, and global shortcut.
    func toggleActiveMode(dockClickHint: CGPoint? = nil) {
        if s.editing { foreground(); return }
        let target = s.prefs.launchMode
        switch presentation {
        case .visible, .presenting:
            if s.mode == target {
                dismiss()
            } else {
                show(target, quickTrigger: dockClickHint)
            }
        case .dismissing:
            show(target, quickTrigger: dockClickHint)
        case .hidden:
            show(target, quickTrigger: dockClickHint)
        }
    }

    func trigger(_ mode: Mode) {
        if s.editing { foreground(); return }
        if s.mode == mode && (presentation == .visible || presentation == .presenting) {
            dismiss()
        } else {
            show(mode)
        }
    }

    var shouldDismissOnOutsideClick: Bool {
        s.mode == .full || (s.quick ? s.prefs.quickOutside : !s.prefs.pinned && s.prefs.outside)
    }

    func installOutsideClickMonitor() {
        guard !testing, !s.editing, outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.transitioning, !self.s.editing,
                      let w = self.main,
                      self.presentation == .visible || self.presentation == .presenting,
                      self.shouldDismissOnOutsideClick else { return }
                let point = NSEvent.mouseLocation
                if w.frame.contains(point) { return }
                if let settings = self.settings, settings.isVisible, settings.frame.contains(point) { return }
                self.lastBlur = Date()
                self.dismiss()
            }
        }
    }

    func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    func foreground() {
        NSApp.activate()
        library?.orderFrontRegardless()
        main?.orderFrontRegardless()
        main?.makeKeyAndOrderFront(nil)
    }

    func remember() {
        guard let main, !s.editing, s.mode != .quick, s.prefs.rememberPage else { return }
        if main.isVisible { s.state.lastPages[s.layout.id] = s.query.isEmpty ? s.page : s.pageBeforeSearch }
    }

    var shouldAutoFocusSearch: Bool {
        !s.editing && s.mode != .quick && s.folder == nil && (s.prefs.search || s.revealSearch)
    }

    func focusSearchIfNeeded() {
        guard shouldAutoFocusSearch else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.shouldAutoFocusSearch,
                  let w = self.main, w.isVisible,
                  let field = self.searchField, field.window === w else { return }
            if field.currentEditor() == nil {
                w.makeFirstResponder(field)
            }
        }
    }

    func show(_ mode: Mode, quickTrigger: CGPoint? = nil) {
        if s.editing { foreground(); return }
        // Always re-resolve OVIA's live Dock tile center on every presentation; NEVER fall back
        // to an arbitrary non-Dock `NSEvent.mouseLocation` (e.g. menu bar or Done button) or stale anchor.
        func quickFrame() -> CGRect {
            let baseScreen: NSScreen = {
                if let hint = quickTrigger,
                   let hitScreen = NSScreen.screens.first(where: { $0.frame.contains(hint) }) {
                    return hitScreen
                }
                return NSScreen.main ?? Windows.display
            }()
            let placement = startQuickPanelTracking(baseScreen, dockClickHint: quickTrigger)
            s.geometry = PanelGeometry(placement: placement)
            return QuickPanelPositioner.windowFrame(for: placement.frame)
        }
        if mode == .quick && s.state.panel.appIDs.isEmpty && !testing {
            organize(quick: true)
            return
        }
        if s.mode == mode, let w = main, w.isVisible {
            if presentation == .dismissing {
                dismissToken += 1
                if mode == .quick { w.setFrame(quickFrame(), display: false) }
                reveal(w)
            }
            foreground()
            focusSearchIfNeeded()
            return
        }
        remember()
        if mode == s.mode, let w = parked {
            releaseWindow?.cancel()
            releaseWindow = nil
            parked = nil
            dismissToken += 1
            main = w
            s.resetNavigation()
            let display = Windows.display
            switch mode {
            case .full:
                dockTracker.stop()
                s.fullScreenSafeTop = display.safeAreaInsets.top
                w.setFrame(display.frame, display: false)
            case .quick:
                w.setFrame(quickFrame(), display: false)
            case .window:
                dockTracker.stop()
                w.maxSize = display.visibleFrame.size
                w.minSize = currentMinWindowSize()
                w.setFrame(restored("window", screen: display), display: false)
                w.level = s.prefs.floating ? .floating : .normal
            }
            w.delegate = self
            reveal(w)
            foreground()
            focusSearchIfNeeded()
            return
        }
        closeSurfaces()
        s.mode = mode
        s.resetNavigation()
        let screen = Windows.display
        let frame: CGRect
        switch mode {
        case .full:
            dockTracker.stop()
            s.fullScreenSafeTop = screen.safeAreaInsets.top
            frame = screen.frame
        case .window:
            dockTracker.stop()
            frame = restored("window", screen: screen)
        case .quick:
            frame = quickFrame()
        }
        main = surface(mode, frame: frame)
        foreground()
        focusSearchIfNeeded()
    }

    static let quickEditCapsuleReserve: CGFloat = 46
    var anchor = CGPoint.zero
    var quickEditAnchor: CGPoint?
    var quickEditCanvasCols = 0
    var quickEditCanvasRows = 0
    var lastQuickTargetFrame: CGRect?
    private var isResizingQuickPanel = false
    private var quickResizeToken = 0

    /// Exact visual size of the Expanded Mode glass bubble itself (excluding the Organize toolbar capsule).
    func quickVisibleBubbleSize(for screen: NSScreen, side: DockSide) -> CGSize {
        let editingQuick = s.editing && s.quick
        let l = editingQuick ? s.layout : s.state.panel
        let count = l.appIDs.count
        let raw = QuickPanelPositioner.panelSize(
            appCount: max(1, count),
            iconSize: CGFloat(l.icon),
            density: l.density,
            fixedColumns: l.columns,
            visibleFrame: screen.visibleFrame,
            side: side
        )
        guard editingQuick else { return raw }
        let maxW = max(180, screen.visibleFrame.width - QuickPanelPositioner.screenMargin * 2)
        return CGSize(width: min(maxW, max(180, raw.width)),
                      height: min(screen.visibleFrame.height * 0.62, raw.height))
    }

    /// Pre-stabilized transparent NSPanel body size during Expanded Mode Organize:
    /// starts at 5 columns × 2 rows (0 `setFrame` calls across 0→1→2→3→4→5→6) and grows
    /// monotonically in both columns and rows when large batches (e.g. Put All Back) are added.
    func quickEditCanvasBodySize(for screen: NSScreen, side: DockSide) -> CGSize {
        let l = s.layout
        let effectiveCount = max(1, l.appIDs.count)
        let desiredCols = l.columns > 0 ? l.columns : max(5, QuickPanelPositioner.columns(for: effectiveCount))
        quickEditCanvasCols = max(max(5, quickEditCanvasCols), desiredCols)
        let activeCols = l.columns > 0 ? l.columns : quickEditCanvasCols
        let requiredRows = max(1, (effectiveCount + max(1, activeCols) - 1) / max(1, activeCols))
        quickEditCanvasRows = max(max(2, quickEditCanvasRows), requiredRows)
        let capacityCount = max(1, activeCols * quickEditCanvasRows)
        let raw = QuickPanelPositioner.panelSize(
            appCount: capacityCount,
            iconSize: CGFloat(l.icon),
            density: l.density,
            fixedColumns: activeCols,
            visibleFrame: screen.visibleFrame,
            side: side
        )
        let maxW = max(180, screen.visibleFrame.width - QuickPanelPositioner.screenMargin * 2)
        let maxH = max(160, screen.visibleFrame.height - QuickPanelPositioner.screenMargin * 2)
        return CGSize(
            width: min(maxW, max(180, raw.width)),
            height: min(maxH, min(screen.visibleFrame.height * 0.68, raw.height + Self.quickEditCapsuleReserve))
        )
    }

    func quickPanelSize(for screen: NSScreen, side: DockSide) -> CGSize {
        if s.editing && s.quick {
            return quickEditCanvasBodySize(for: screen, side: side)
        }
        return quickVisibleBubbleSize(for: screen, side: side)
    }

    func computeQuickEditPlacement(screen: NSScreen,
                                   side: DockSide,
                                   refAnchor: CGPoint) -> (canvasBodyFrame: CGRect,
                                                           bubblePlacement: QuickPanelPlacement,
                                                           editGeo: QuickEditLayoutGeometry,
                                                           hitRects: [CGRect]) {
        let visible = screen.visibleFrame.insetBy(dx: QuickPanelPositioner.screenMargin,
                                                  dy: QuickPanelPositioner.screenMargin)
        let canvasRaw = quickEditCanvasBodySize(for: screen, side: side)
        let cw = min(canvasRaw.width, max(40, visible.width)).rounded()
        let ch = min(canvasRaw.height, max(40, visible.height)).rounded()
        let cx: CGFloat
        let cy: CGFloat
        switch side {
        case .bottom:
            cx = min(max(refAnchor.x - cw * 0.5, visible.minX), visible.maxX - cw)
            cy = min(max(refAnchor.y, visible.minY), visible.maxY - ch)
        case .left:
            cx = min(max(refAnchor.x, visible.minX), visible.maxX - cw)
            cy = min(max(refAnchor.y - ch * 0.5, visible.minY), visible.maxY - ch)
        case .right:
            cx = min(max(refAnchor.x - cw, visible.minX), visible.maxX - cw)
            cy = min(max(refAnchor.y - ch * 0.5, visible.minY), visible.maxY - ch)
        }
        let canvasBodyFrame = CGRect(x: cx.rounded(), y: cy.rounded(), width: cw, height: ch)

        let bubbleRaw = quickVisibleBubbleSize(for: screen, side: side)
        let bw = min(cw, bubbleRaw.width).rounded()
        let bh = min(max(80, ch - Self.quickEditCapsuleReserve), bubbleRaw.height).rounded()
        let bx: CGFloat
        let by: CGFloat
        switch side {
        case .bottom:
            bx = min(max(canvasBodyFrame.minX, (refAnchor.x - bw * 0.5).rounded()), canvasBodyFrame.maxX - bw)
            by = canvasBodyFrame.minY
        case .left:
            bx = canvasBodyFrame.minX
            by = min(max(canvasBodyFrame.minY, (refAnchor.y - bh * 0.5).rounded()),
                     max(canvasBodyFrame.minY, canvasBodyFrame.maxY - Self.quickEditCapsuleReserve - bh))
        case .right:
            bx = canvasBodyFrame.maxX - bw
            by = min(max(canvasBodyFrame.minY, (refAnchor.y - bh * 0.5).rounded()),
                     max(canvasBodyFrame.minY, canvasBodyFrame.maxY - Self.quickEditCapsuleReserve - bh))
        }
        let bubbleBodyFrame = CGRect(x: bx.rounded(), y: by.rounded(), width: bw, height: bh)
        let axisLength = side == .bottom ? bubbleBodyFrame.width : bubbleBodyFrame.height
        let safeInset = min(QuickPanelPositioner.arrowSafeInset, max(0, axisLength * 0.5 - 2))
        let rawTip: CGFloat
        switch side {
        case .bottom: rawTip = refAnchor.x - bubbleBodyFrame.minX
        case .left, .right: rawTip = bubbleBodyFrame.maxY - refAnchor.y
        }
        let tip = min(max(rawTip, safeInset), axisLength - safeInset).rounded()
        let bubblePlacement = QuickPanelPlacement(side: side,
                                                  frame: bubbleBodyFrame,
                                                  tipOffset: tip,
                                                  clearance: QuickPanelPositioner.defaultClearance)

        let localX = bubbleBodyFrame.minX - canvasBodyFrame.minX
        let localTopY = canvasBodyFrame.maxY - bubbleBodyFrame.maxY
        let editGeo = QuickEditLayoutGeometry(
            canvasSize: CGSize(width: cw, height: ch),
            bubbleSize: CGSize(width: bw, height: bh),
            bubbleOrigin: CGPoint(x: localX, y: localTopY),
            bubbleTip: tip
        )

        let halo = QuickPanelPositioner.haloInset
        let winBubbleX = halo + localX
        let winBubbleY = halo + (bubbleBodyFrame.minY - canvasBodyFrame.minY)
        let winBubbleRect = CGRect(x: winBubbleX, y: winBubbleY, width: bw, height: bh).insetBy(dx: -10, dy: -10)
        let capW = min(180, cw)
        let winCapsuleRect = CGRect(x: winBubbleX + (bw - capW) * 0.5, y: winBubbleY + bh + 4, width: capW, height: 44)
        return (canvasBodyFrame, bubblePlacement, editGeo, [winBubbleRect, winCapsuleRect])
    }

    /// Computes the exact `(active screen, tangential Dock icon center, locked static perpendicular baseline)`
    /// reference point for Expanded Mode Organize, preserving the true `midX` even when the
    /// bubble body is clamped inward near the left/right screen edges.
    func resolveLiveQuickEditAnchor(for screen: NSScreen) -> (screen: NSScreen, side: DockSide, refAnchor: CGPoint) {
        let (liveAnchor, source) = dockTracker.resolveLiveAnchor(screen: screen)
        s.panelAnchorSource = source
        let activeScreen = NSScreen.screens.first { $0.frame == liveAnchor.screenFrame } ?? screen
        let seedSize = quickVisibleBubbleSize(for: activeScreen, side: liveAnchor.side)
        let seedPlacement = QuickPanelPositioner.resolve(anchor: liveAnchor, size: seedSize)
        let ref: CGPoint
        switch liveAnchor.side {
        case .bottom:
            ref = CGPoint(x: liveAnchor.axisCoordinate, y: seedPlacement.frame.minY)
        case .left:
            ref = CGPoint(x: seedPlacement.frame.minX, y: liveAnchor.axisCoordinate)
        case .right:
            ref = CGPoint(x: seedPlacement.frame.maxX, y: liveAnchor.axisCoordinate)
        }
        anchor = ref
        return (activeScreen, liveAnchor.side, ref)
    }

    func startQuickPanelTracking(_ screen: NSScreen, dockClickHint: CGPoint?) -> QuickPanelPlacement {
        let config = DockConfiguration.readCurrent()
        let size = quickPanelSize(for: screen, side: config.orientation)
        var animateNextTipExit = false
        dockTracker.onDockBandTransition = { isInside in
            if !isInside { animateNextTipExit = true }
        }
        dockTracker.onUpdate = { [weak self] placement, source in
            guard let self, self.s.mode == .quick, let w = self.main else { return }
            self.s.panelAnchorSource = source
            if self.s.editing {
                // Live pointer tracking inside Expanded Organize Mode with ZERO NSWindow.setFrame churn:
                // glide the bottom arrow tip inside the pre-allocated canvas while keeping Y locked.
                let bubbleFrame = self.s.geometry.frame
                let axisLength = placement.side == .bottom ? bubbleFrame.width : bubbleFrame.height
                let safeInset = min(QuickPanelPositioner.arrowSafeInset, max(0, axisLength * 0.5 - 2))
                let liveTarget: CGFloat
                switch placement.side {
                case .bottom: liveTarget = placement.frame.minX + placement.tipOffset - bubbleFrame.minX
                case .left, .right: liveTarget = bubbleFrame.maxY - (placement.frame.maxY - placement.tipOffset)
                }
                let clampedTip = min(max(liveTarget, safeInset), axisLength - safeInset).rounded()
                if abs(self.s.quickEditGeometry.bubbleTip - clampedTip) >= 0.5 {
                    let shouldAnimate = animateNextTipExit && self.s.motion
                    animateNextTipExit = false
                    var updatedEdit = self.s.quickEditGeometry
                    updatedEdit.bubbleTip = clampedTip
                    let updatedGeo = PanelGeometry(placement: QuickPanelPlacement(
                        side: placement.side,
                        frame: bubbleFrame,
                        tipOffset: clampedTip,
                        clearance: placement.clearance
                    ))
                    if shouldAnimate {
                        withAnimation(.spring(duration: 0.15, bounce: 0)) {
                            self.s.quickEditGeometry = updatedEdit
                            self.s.geometry = updatedGeo
                        }
                    } else {
                        self.s.quickEditGeometry = updatedEdit
                        self.s.geometry = updatedGeo
                    }
                } else {
                    animateNextTipExit = false
                }
                return
            }
            let winFrame = QuickPanelPositioner.windowFrame(for: placement.frame)
            let frameChanged = w.frame != winFrame
            let shouldAnimateTip = animateNextTipExit && !frameChanged && self.s.motion
            animateNextTipExit = false
            if shouldAnimateTip {
                withAnimation(.spring(duration: 0.15, bounce: 0)) {
                    self.s.geometry = PanelGeometry(placement: placement)
                }
            } else {
                self.s.geometry = PanelGeometry(placement: placement)
            }
            if frameChanged {
                w.setFrame(winFrame, display: true, animate: false)
            }
        }
        let (placement, source) = dockTracker.start(screen: screen, dockClickHint: dockClickHint, panelSize: size)
        s.panelAnchorSource = source
        anchor = CGPoint(x: placement.frame.minX + placement.tipOffset, y: placement.frame.minY)
        return placement
    }

    func panel(_ screen: NSScreen, _ point: CGPoint? = nil) -> PanelGeometry {
        let (liveAnchor, source) = dockTracker.resolveLiveAnchor(screen: screen, dockClickHint: point)
        s.panelAnchorSource = source
        let size = quickVisibleBubbleSize(for: screen, side: liveAnchor.side)
        let resolved = QuickPanelPositioner.resolve(anchor: liveAnchor, size: size)
        anchor = CGPoint(x: liveAnchor.axisCoordinate, y: resolved.frame.minY)
        return PanelGeometry(placement: resolved)
    }

    func resizePanel(animated: Bool = false) {
        guard s.mode == .quick, let main, let screen = main.screen else { return }
        if s.editing {
            // Re-read OVIA's live horizontal Dock center while keeping the static vertical baseline locked.
            let live = resolveLiveQuickEditAnchor(for: screen)
            let activeScreen = live.screen
            let side = live.side
            let refAnchor: CGPoint
            if let lockedPrev = quickEditAnchor {
                switch side {
                case .bottom: refAnchor = CGPoint(x: live.refAnchor.x, y: lockedPrev.y)
                case .left, .right: refAnchor = CGPoint(x: lockedPrev.x, y: live.refAnchor.y)
                }
            } else {
                refAnchor = live.refAnchor
            }
            quickEditAnchor = refAnchor
            let resolved = computeQuickEditPlacement(screen: activeScreen, side: side, refAnchor: refAnchor)
            let targetWinFrame = QuickPanelPositioner.windowFrame(for: resolved.canvasBodyFrame)
            if s.geometry != PanelGeometry(placement: resolved.bubblePlacement) {
                s.geometry = PanelGeometry(placement: resolved.bubblePlacement)
            }
            if s.quickEditGeometry != resolved.editGeo {
                s.quickEditGeometry = resolved.editGeo
            }
            (main as? LauncherPanel)?.interactiveHitRects = resolved.hitRects
            anchor = refAnchor

            // Because canvas width is pre-sized to 5 columns and canvas height only grows monotonically
            // beyond the pre-allocated 2-row buffer, 0→1→2→3→4→5→6→5 executes ZERO NSWindow.setFrame calls!
            if abs(main.frame.minX - targetWinFrame.minX) < 0.5,
               abs(main.frame.minY - targetWinFrame.minY) < 0.5,
               abs(main.frame.width - targetWinFrame.width) < 0.5,
               abs(main.frame.height - targetWinFrame.height) < 0.5 {
                lastQuickTargetFrame = main.frame
                return
            }
            lastQuickTargetFrame = targetWinFrame
            quickResizeToken += 1
            isResizingQuickPanel = true
            main.setFrame(targetWinFrame, display: true, animate: false)
            isResizingQuickPanel = false
            return
        }
        (main as? LauncherPanel)?.interactiveHitRects = nil
        let config = DockConfiguration.readCurrent()
        let size = quickPanelSize(for: screen, side: config.orientation)
        if let updated = dockTracker.updatePanelSize(size) {
            s.geometry = PanelGeometry(placement: updated)
            main.setFrame(QuickPanelPositioner.windowFrame(for: updated.frame), display: true, animate: s.motion && main.isVisible)
        } else {
            let g = panel(screen)
            s.geometry = g
            main.setFrame(QuickPanelPositioner.windowFrame(for: g.frame), display: true, animate: s.motion && main.isVisible)
        }
    }

    func currentMinWindowSize() -> CGSize {
        let l = s.editing ? s.state.editing : s.state.active
        return GridMetrics.minimumWindowSize(columns: l.resolvedColumns,
                                             rows: l.resolvedRows,
                                             showNames: s.prefs.names,
                                             fontSize: s.prefs.font)
    }

    func surface(_ mode: Mode, frame: CGRect) -> NSWindow {
        let w = Windows.make(mode, frame: frame, title: s.editing ? tr("Organize") : "OVIA")
        if mode == .window {
            if s.prefs.floating && !s.editing { w.level = .floating }
            w.maxSize = (w.screen ?? Windows.display).visibleFrame.size
            w.minSize = currentMinWindowSize()
            if let glass = w as? GlassWindow {
                glass.updateGlassAppearance(material: s.prefs.material, tintOpacity: s.prefs.opacity)
            }
        }
        let view = NSHostingView(rootView: LauncherView(s: s, index: s.index))
        view.sizingOptions = []
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.layer?.isOpaque = false
        w.installContent(view)
        w.delegate = self
        w.alphaValue = 0
        reveal(w)
        return w
    }

    func reveal(_ w: NSWindow) {
        dismissToken += 1
        presentToken += 1
        let token = presentToken
        presentation = .presenting
        if !s.editing { installOutsideClickMonitor() }
        if let glass = w as? GlassWindow, !s.editing {
            glass.prepareForPresent(motion: s.motion)
            glass.animatePresent(motion: s.motion) { [weak self] in
                guard let self, self.presentToken == token, self.presentation == .presenting else { return }
                self.presentation = .visible
            }
            return
        }
        guard s.motion else {
            w.alphaValue = 1
            if w.hasShadow { w.invalidateShadow() }
            presentation = .visible
            return
        }
        let end = w.frame
        if w.alphaValue <= 0.02 {
            w.alphaValue = 0
            if !s.editing && w.styleMask.contains(.borderless) && w.level == .popUpMenu {
                var start = end.insetBy(dx: 6, dy: 6)
                switch s.geometry.side {
                case .left: start.origin.x -= 12
                case .right: start.origin.x += 12
                case .bottom: start.origin.y -= 12
                }
                w.setFrame(start, display: false)
            }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.11
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if !s.editing && w.frame != end { w.animator().setFrame(end, display: true) }
            w.animator().alphaValue = 1
        } completionHandler: { [weak self, weak w] in
            MainActor.assumeIsolated {
                if let w, w.hasShadow { w.invalidateShadow() }
                guard let self, self.presentToken == token, self.presentation == .presenting else { return }
                self.presentation = .visible
            }
        }
    }

    func closeSurfaces() {
        dismissToken += 1
        presentToken += 1
        removeOutsideClickMonitor()
        dockTracker.stop()
        transitioning = true
        releaseWindow?.cancel()
        releaseWindow = nil
        for w in [main, library, parked].compactMap({ $0 }) {
            w.makeFirstResponder(nil)
            w.delegate = nil
            w.orderOut(nil)
            w.installContent(nil)
            w.contentView = nil
            w.close()
        }
        main = nil; library = nil; searchField = nil; parked = nil
        quickEditAnchor = nil; quickEditCanvasCols = 0; quickEditCanvasRows = 0; lastQuickTargetFrame = nil
        isResizingQuickPanel = false; quickResizeToken += 1
        InternalDragBridge.shared.clear()
        s?.quickEditGeometry = QuickEditLayoutGeometry()
        presentation = .hidden
        transitioning = false
    }

    func dismiss() {
        guard !s.editing, let w = main else { return }
        remember()
        dismissToken += 1
        presentToken += 1
        removeOutsideClickMonitor()
        dockTracker.stop()
        GridInput.InputView.resetInteraction(in: w.contentView)
        presentation = .dismissing
        let id = dismissToken
        let finish = { [weak self] in
            guard let self, id == self.dismissToken else { return }
            w.delegate = nil
            w.orderOut(nil)
            w.makeFirstResponder(nil)
            self.main = nil
            self.parked = w
            self.presentation = .hidden
            let task = DispatchWorkItem { [weak self] in
                guard let self, self.parked != nil, self.main == nil else { return }
                self.closeSurfaces()
            }
            self.releaseWindow = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: task)
            if !self.s.prefs.resident && self.settings == nil { NSApp.terminate(nil) }
        }
        if let glass = w as? GlassWindow, !s.editing {
            glass.animateDismiss(motion: s.motion) { finish() }
            return
        }
        if !s.motion { finish(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.09
            w.animator().alphaValue = 0
        } completionHandler: { DispatchQueue.main.async { finish() } }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !testing, let s, !transitioning, let w = notification.object as? NSWindow, w === main,
              !s.editing, w.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        if shouldDismissOnOutsideClick {
            lastBlur = Date()
            dismiss()
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if !transitioning {
            registrar.resumeAll()
        }
        guard !testing, let s, !transitioning else { return }
        GridInput.InputView.resetInteraction(in: main?.contentView)
        guard !s.editing, let w = main,
              w.attachedSheet == nil, NSApp.modalWindow == nil,
              shouldDismissOnOutsideClick else { return }
        lastBlur = Date()
        dismiss()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === settings {
            settings = nil
            sender.contentView = nil
            registrar.resumeAll()
            if !testing && main == nil && !s.prefs.resident { NSApp.terminate(nil) }
            return true
        }
        if s.editing {
            cancelEdit()
        } else { dismiss() }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === settings {
            settings = nil
            w.contentView = nil
            registrar.resumeAll()
        }
    }

    func windowDidEndLiveResize(_ n: Notification) { saveFrame(n) }
    func windowDidMove(_ n: Notification) {
        if let w = n.object as? NSWindow, w === main, s.mode == .quick {
            // Expanded Mode bubble baseline is strictly locked; ignore window movement notifications.
            return
        }
        saveFrame(n)
    }
    func windowDidChangeScreen(_ n: Notification) {
        if let w = n.object as? NSWindow, w === main, s.mode == .full, let screen = w.screen {
            s.fullScreenSafeTop = screen.safeAreaInsets.top
        }
        saveFrame(n)
    }
    func saveFrame(_ n: Notification) {
        guard let w = n.object as? NSWindow, w.styleMask.contains(.resizable),
              w === main || w === library, let screen = w.screen else { return }
        w.maxSize = screen.visibleFrame.size
        let name = w === library ? "library" : s.editing ? "edit" : "window"
        s.state.frames[frameKey(name, screen)] = w.frame
        s.state.frames[name] = w.frame
    }

    func frameKey(_ name: String, _ screen: NSScreen) -> String {
        name + "-" + String(describing: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? screen.localizedName)
    }

    func restored(_ name: String, screen: NSScreen) -> CGRect {
        let v = screen.visibleFrame
        if name != "window", let saved = s.state.frames[name],
           let target = NSScreen.screens.first(where: { $0.visibleFrame.contains(CGPoint(x: saved.midX, y: saved.midY)) }) {
            var adjusted = saved
            if name == "library" && adjusted.width < 480 { adjusted.size.width = 480 }
            return fit(adjusted, target.visibleFrame)
        }
        if let saved = s.state.frames[frameKey(name, screen)] {
            var adjusted = saved
            if name == "library" && adjusted.width < 480 { adjusted.size.width = 480 }
            return fit(adjusted, v)
        }
        if name == "window" {
            let width = min(960, v.width * 0.84)
            let height = min(680, v.height * 0.83)
            return fit(CGRect(x: v.midX - width / 2, y: v.midY - height / 2, width: width, height: height), v)
        }
        // Balanced side-by-side finished Window ("edit") + Unorganized ("library") pair
        let libW = min(500, max(480, v.width * 0.32))
        let editW = min(960, max(560, min(v.width * 0.54, v.width - libW - 36)))
        let gap: CGFloat = 20
        let pairW = editW + gap + libW
        let height = min(680, v.height * 0.83)
        let startX = v.midX - pairW * 0.5
        let x = name == "library" ? startX + editW + gap : startX
        let width = name == "library" ? libW : editW
        return fit(CGRect(x: x, y: v.midY - height / 2, width: width, height: height), v)
    }

    func fit(_ frame: CGRect, _ v: CGRect) -> CGRect {
        let w = min(frame.width, v.width), h = min(frame.height, v.height)
        return CGRect(x: min(max(frame.minX, v.minX), v.maxX - w), y: min(max(frame.minY, v.minY), v.maxY - h), width: w, height: h)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { repairFrames() }
    func repairFrames() {
        for w in [main, library, settings].compactMap({ $0 }) {
            let screen = w.screen ?? Windows.display
            if w === main && s.mode == .quick {
                if s.editing { resizePanel() } else { dismiss() }
                continue
            }
            if w === main && s.mode == .full { s.fullScreenSafeTop = screen.safeAreaInsets.top }
            w.setFrame(w === main && s.mode == .full ? screen.frame : fit(w.frame, screen.visibleFrame), display: true)
        }
    }
}
