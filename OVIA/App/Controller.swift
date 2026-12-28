import SwiftUI
import Combine

enum PresentationState: Equatable {
    case hidden
    case presenting
    case visible
    case dismissing
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    var s: Session!
    var main: NSWindow?
    private var parked: NSWindow?
    private var releaseWindow: DispatchWorkItem?
    var library: NSWindow?
    var settings: NSWindow?
    var status: NSStatusItem?
    var keyMonitor: Any?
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
        let launchPoint = NSEvent.mouseLocation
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
                    self.show(self.s.prefs.launchMode, quickTrigger: launchPoint)
                }.store(in: &tokens)
            } else {
                show(s.prefs.launchMode, quickTrigger: launchPoint)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let s else { return false }
        if s.editing { foreground(); return false }
        let now = ProcessInfo.processInfo.systemUptime
        if launchedAt > 0 && now - launchedAt < 0.28 { return false }
        if Date().timeIntervalSince(lastBlur) < 0.22 { return false }
        toggleActiveMode()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let s, !s.loadFailed else {
            trackpadGesture.setEnabled(false)
            return .terminateNow
        }
        remember()
        if s.flush() {
            trackpadGesture.setEnabled(false)
            return .terminateNow
        }
        let quit = confirm(tr("Save failed. Quit without saving?"))
        if quit { trackpadGesture.setEnabled(false) }
        return quit ? .terminateNow : .terminateCancel
    }

    func menuDidClose(_ menu: NSMenu) {
        if status?.menu === menu {
            status?.menu = nil
        }
    }

    func configure() {
        let p = s.prefs
        setLanguage(p.language)
        NSApp.appearance = p.appearance == 0 ? nil : NSAppearance(named: p.appearance == 1 ? .aqua : .darkAqua)
        if p.status && status == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = OVIAIcon.templateImage(.grid, size: 16)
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
            glass.updateGlassAppearance(material: p.material, tintOpacity: p.opacity)
            glass.minSize = currentMinWindowSize()
        }
        if let glassLib = library as? GlassWindow {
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
    func toggleActiveMode() {
        if s.editing { foreground(); return }
        let target = s.prefs.launchMode
        switch presentation {
        case .visible, .presenting:
            if s.mode == target {
                dismiss()
            } else {
                show(target)
            }
        case .dismissing:
            show(target)
        case .hidden:
            show(target)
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

    func foreground() {
        NSApp.activate()
        library?.orderFront(nil)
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
        // A cold launch may finish indexing after the pointer leaves the Dock.
        func quickFrame() -> CGRect {
            let point = quickTrigger ?? NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? Windows.display
            let placement = startQuickPanelTracking(screen, point)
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

    var anchor = CGPoint.zero

    func quickPanelSize(for screen: NSScreen, side: DockSide) -> CGSize {
        let l = s.state.panel
        return QuickPanelPositioner.panelSize(
            appCount: l.appIDs.count,
            iconSize: CGFloat(l.icon),
            density: l.density,
            fixedColumns: l.columns,
            visibleFrame: screen.visibleFrame,
            side: side
        )
    }

    func startQuickPanelTracking(_ screen: NSScreen, _ triggerPoint: CGPoint) -> QuickPanelPlacement {
        anchor = triggerPoint
        let config = DockConfiguration.readCurrent()
        let size = quickPanelSize(for: screen, side: config.orientation)
        dockTracker.onUpdate = { [weak self] placement, source in
            guard let self, self.s.mode == .quick, !self.s.editing, let w = self.main else { return }
            self.s.panelAnchorSource = source
            self.s.geometry = PanelGeometry(placement: placement)
            let winFrame = QuickPanelPositioner.windowFrame(for: placement.frame)
            if w.frame != winFrame {
                w.setFrame(winFrame, display: true, animate: false)
            }
        }
        let (placement, source) = dockTracker.start(screen: screen, triggerPoint: triggerPoint, panelSize: size)
        s.panelAnchorSource = source
        return placement
    }

    func panel(_ screen: NSScreen, _ point: CGPoint) -> PanelGeometry {
        anchor = point
        let config = DockConfiguration.readCurrent()
        let size = quickPanelSize(for: screen, side: config.orientation)
        let estimated = QuickPanelPositioner.estimatedAnchor(
            screen: screen.frame,
            visible: screen.visibleFrame,
            triggerPoint: point,
            cursorPoint: point,
            configuration: config
        )
        return PanelGeometry(placement: QuickPanelPositioner.resolve(anchor: estimated, size: size))
    }

    func resizePanel() {
        guard s.mode == .quick, !s.editing, let main, let screen = main.screen else { return }
        let config = DockConfiguration.readCurrent()
        let size = quickPanelSize(for: screen, side: config.orientation)
        if let updated = dockTracker.updatePanelSize(size) {
            s.geometry = PanelGeometry(placement: updated)
            main.setFrame(QuickPanelPositioner.windowFrame(for: updated.frame), display: true, animate: s.motion && main.isVisible)
        } else {
            let g = panel(screen, anchor)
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
        guard s.motion else {
            w.alphaValue = 1
            if w.hasShadow { w.invalidateShadow() }
            presentation = .visible
            return
        }
        let end = w.frame
        if w.alphaValue <= 0.02 {
            w.alphaValue = 0
            if w.styleMask.contains(.borderless) && w.level == .popUpMenu {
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
            context.duration = 0.20
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if w.frame != end { w.animator().setFrame(end, display: true) }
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
        presentation = .hidden
        transitioning = false
    }

    func dismiss() {
        guard !s.editing, let w = main else { return }
        remember()
        dismissToken += 1
        presentToken += 1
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
        if !s.motion { finish(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            w.animator().alphaValue = 0
        } completionHandler: { DispatchQueue.main.async { finish() } }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !transitioning, let w = notification.object as? NSWindow, w === main,
              !s.editing, w.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        if s.mode == .full || (s.quick ? s.prefs.quickOutside : !s.prefs.pinned && s.prefs.outside) {
            lastBlur = Date()
            dismiss()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === settings { settings = nil; if main == nil && !s.prefs.resident { NSApp.terminate(nil) }; return true }
        if s.editing {
            if confirm(tr("Discard this draft?")) { endEdit(save: false) }
        } else { dismiss() }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === settings { settings = nil }
    }

    func windowDidEndLiveResize(_ n: Notification) { saveFrame(n) }
    func windowDidMove(_ n: Notification) { saveFrame(n) }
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
            return fit(saved, target.visibleFrame)
        }
        if let saved = s.state.frames[frameKey(name, screen)] { return fit(saved, v) }
        let width = min(name == "library" ? 460 : 960, name == "window" ? v.width * 0.84 : max(380, v.width * 0.42))
        let height = min(680, v.height * 0.83)
        let x = name == "window" ? v.midX - width / 2 : name == "library" ? v.midX + 12 : v.midX - width - 12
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
            if w === main && s.mode == .quick { dismiss(); continue }
            if w === main && s.mode == .full { s.fullScreenSafeTop = screen.safeAreaInsets.top }
            w.setFrame(w === main && s.mode == .full ? screen.frame : fit(w.frame, screen.visibleFrame), display: true)
        }
    }
}
