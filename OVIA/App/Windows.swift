import SwiftUI
import AppKit

enum Mode: String, Codable, CaseIterable { case full, window, quick }

final class LauncherPanel: NSPanel {
    /// Window-coordinate rectangles (bottom-left origin) allowed to receive normal mouse clicks
    /// while Expanded Mode Organize uses a pre-sized 5-column transparent canvas.
    /// `nil` outside Organize Mode so normal outside-halo clicks still dismiss when configured.
    var interactiveHitRects: [CGRect]?
    /// When true (Full Screen mode), scroll-wheel and two-finger trackpad swipes anywhere
    /// outside the Search Bar capsule are forwarded to the active unobstructed main grid.
    var routesFullScreenScrollWheel = false
    private(set) var setFrameCallCount = 0

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Keep the transparent shadow halo gutter un-clamped near screen edges and Dock.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        if frame != frameRect {
            setFrameCallCount += 1
        }
        super.setFrame(frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        if frame != frameRect {
            setFrameCallCount += 1
        }
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
    }

    func resetSetFrameCallCount() {
        setFrameCallCount = 0
    }

    override func sendEvent(_ event: NSEvent) {
        if routesFullScreenScrollWheel,
           routePagedSurfaceScrollWheelIfNeeded(event, fullScreen: true) {
            return
        }
        super.sendEvent(event)
    }

    func searchCapsuleRectInWindow() -> CGRect? {
        searchCapsuleRectInWindow(fullScreen: true)
    }
}

extension NSWindow {
    fileprivate func routePagedSurfaceScrollWheelIfNeeded(_ event: NSEvent, fullScreen: Bool) -> Bool {
        guard event.type == .scrollWheel,
              let root = contentView,
              let mainGrid = Self.findActiveMainGridInput(in: root) else {
            return false
        }
        let windowPoint = event.window != nil ? event.locationInWindow : convertPoint(fromScreen: event.locationInWindow)
        if event.window != nil {
            let rootPoint = root.convert(windowPoint, from: nil)
            if let hit = root.hitTest(rootPoint),
               hit === mainGrid || hit.isDescendant(of: mainGrid) {
                return false
            }
        }
        if !mainGrid.isTrackingScrollSwipe,
           isPointInsideSearchCapsule(windowPoint, in: root, fullScreen: fullScreen) {
            return false
        }
        mainGrid.scrollWheel(with: event)
        return true
    }

    func searchCapsuleRectInWindow(fullScreen: Bool) -> CGRect? {
        guard let root = contentView, let field = Self.findSearchTextField(in: root) else {
            return nil
        }
        let fieldRect = field.convert(field.bounds, to: nil)
        let capsuleWidth = fullScreen
            ? min(620, max(320, (frame.width * 0.44).rounded()))
            : min(480, max(264, (frame.width * 0.47).rounded()))
        let capsuleHeight: CGFloat = fullScreen ? 58 : 48
        return CGRect(
            x: frame.width * 0.5 - capsuleWidth * 0.5,
            y: fieldRect.midY - capsuleHeight * 0.5,
            width: capsuleWidth,
            height: capsuleHeight
        ).union(fieldRect)
    }

    fileprivate func isPointInsideSearchCapsule(_ windowPoint: CGPoint, in root: NSView, fullScreen: Bool) -> Bool {
        let rootPoint = root.convert(windowPoint, from: nil)
        if let hit = root.hitTest(rootPoint),
           let field = Self.findSearchTextField(in: root),
           hit === field || hit.isDescendant(of: field) {
            return true
        }
        guard let capsule = searchCapsuleRectInWindow(fullScreen: fullScreen) else { return false }
        return capsule.contains(windowPoint)
    }

    fileprivate static func findActiveMainGridInput(in view: NSView) -> GridInput.InputView? {
        if let input = view as? GridInput.InputView,
           input.config.insideFolderID == nil,
           !input.config.obscured,
           !input.isHiddenOrHasHiddenAncestor {
            return input
        }
        for sub in view.subviews {
            if let found = findActiveMainGridInput(in: sub) {
                return found
            }
        }
        return nil
    }

    fileprivate static func findSearchTextField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField,
           field.identifier?.rawValue == "OVIASearchField",
           !field.isHiddenOrHasHiddenAncestor {
            return field
        }
        for sub in view.subviews {
            if let found = findSearchTextField(in: sub) {
                return found
            }
        }
        return nil
    }
}

/// Transparent root wrapper for `LauncherPanel` that passes clicks in unused pre-allocated
/// canvas whitespace through (`hitTest` returns `nil`) while keeping the visible bubble and
/// toolbar capsule fully interactive and CoreDrag `NSDraggingDestination` intact.
@MainActor
final class QuickPanelHostView: NSView {
    func setHostedContent(_ view: NSView?) {
        subviews.forEach { $0.removeFromSuperview() }
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.width, .height]
        view.frame = bounds
        addSubview(view)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        for sub in subviews {
            sub.frame = bounds
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if let panel = window as? LauncherPanel,
           let rects = panel.interactiveHitRects,
           !InternalDragBridge.shared.isDraggingActive {
            guard rects.contains(where: { $0.contains(local) }) else {
                return nil
            }
        }
        return super.hitTest(point)
    }
}

/// Borderless resizable window that renders a single continuous Liquid Glass
/// rounded-rect shell (32–40pt radius) with real system traffic lights seated
/// cleanly inside the glass surface and full 8-direction native resize edges.
@MainActor
final class GlassWindow: NSWindow {
    let glassContainer = GlassWindowShellView()

    private var lastShadowSize: CGSize = .zero
    private var transformToken = 0
    private var appAppearanceObservation: NSKeyValueObservation?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if routePagedSurfaceScrollWheelIfNeeded(event, fullScreen: false) {
            return
        }
        super.sendEvent(event)
    }

    var cornerRadius: CGFloat {
        get { glassContainer.cornerRadius }
        set { glassContainer.cornerRadius = newValue }
    }

    init(contentRect: CGRect, title: String, showTrafficLights: Bool = true) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .resizable],
                   backing: .buffered,
                   defer: false)
        self.title = title
        self.isReleasedWhenClosed = false
        self.isRestorable = false
        self.tabbingMode = .disallowed
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovableByWindowBackground = false
        self.collectionBehavior = [.fullScreenNone, .managed]
        glassContainer.autoresizingMask = [.width, .height]
        glassContainer.frame = NSRect(origin: .zero, size: contentRect.size)
        glassContainer.showTrafficLights = showTrafficLights
        super.contentView = glassContainer
        glassContainer.attach(to: self)
        initialFirstResponder = glassContainer
        syncAppearanceFromApp()
        appAppearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.syncAppearanceFromApp()
            }
        }
        updateCornerRadius()
        lastShadowSize = frame.size
        invalidateShadow()
    }

    /// Keeps the outer NSWindow on `.aqua` so macOS WindowServer renders a soft drop shadow
    /// without baking the legacy 1px Dark Mode black window rim outside Liquid Glass, while
    /// forwarding the true light/dark effective appearance to `glassContainer` and its subtree.
    func syncAppearanceFromApp() {
        let sourceAppearance = NSApp.appearance ?? NSApp.effectiveAppearance
        let isDark = sourceAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let lightWindowAppearance = NSAppearance(named: .aqua)
        if appearance?.name != lightWindowAppearance?.name {
            appearance = lightWindowAppearance
        }
        let targetContentAppearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if glassContainer.appearance?.name != targetContentAppearance?.name {
            glassContainer.appearance = targetContentAppearance
            glassContainer.refreshAppearance()
            invalidateShadow()
        }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        updateCornerRadius()
        if frame.size != lastShadowSize {
            lastShadowSize = frame.size
            invalidateShadow()
        }
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
        updateCornerRadius()
        if frame.size != lastShadowSize {
            lastShadowSize = frame.size
            invalidateShadow()
        }
    }

    func updateCornerRadius() {
        let shortSide = min(frame.width, frame.height)
        let target = min(40, max(32, (shortSide * 0.056).rounded()))
        if abs(glassContainer.cornerRadius - target) > 0.5 {
            glassContainer.cornerRadius = target
            invalidateShadow()
        }
    }

    func updateGlassAppearance(material: Int, tintOpacity: Double) {
        glassContainer.updateAppearance(material: material, tintOpacity: tintOpacity)
    }

    /// Computes a centered transform without altering layer anchorPoint or frame.
    func centeredTransform(scale: CGFloat, translateY: CGFloat) -> CATransform3D {
        let bounds = glassContainer.bounds
        let cx = bounds.midX
        let cy = bounds.midY
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy + translateY, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }

    func prepareForPresent(motion: Bool) {
        transformToken += 1
        guard let layer = glassContainer.layer else { return }
        if !motion {
            layer.removeAnimation(forKey: "oviaTransform")
            layer.transform = CATransform3DIdentity
            return
        }
        if alphaValue <= 0.02 {
            layer.removeAnimation(forKey: "oviaTransform")
            layer.transform = centeredTransform(scale: 0.96, translateY: -4)
        }
    }

    func animatePresent(motion: Bool, completion: @escaping () -> Void) {
        transformToken += 1
        let token = transformToken
        guard let layer = glassContainer.layer else {
            alphaValue = 1
            if hasShadow { invalidateShadow() }
            completion()
            return
        }
        guard motion else {
            layer.removeAnimation(forKey: "oviaTransform")
            layer.transform = CATransform3DIdentity
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    if let self, self.transformToken == token, self.hasShadow { self.invalidateShadow() }
                    completion()
                }
            }
            return
        }
        let startTransform = layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey: "oviaTransform")
        layer.transform = CATransform3DIdentity
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 1.0
        spring.stiffness = 620
        spring.damping = 44
        spring.initialVelocity = 0
        spring.duration = min(0.16, spring.settlingDuration)
        spring.isRemovedOnCompletion = true
        layer.add(spring, forKey: "oviaTransform")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.transformToken == token {
                    self.glassContainer.layer?.removeAnimation(forKey: "oviaTransform")
                    self.glassContainer.layer?.transform = CATransform3DIdentity
                    if self.hasShadow { self.invalidateShadow() }
                }
                completion()
            }
        }
    }

    func animateDismiss(motion: Bool, completion: @escaping () -> Void) {
        transformToken += 1
        let token = transformToken
        guard let layer = glassContainer.layer else {
            alphaValue = 0
            completion()
            return
        }
        guard motion else {
            layer.removeAnimation(forKey: "oviaTransform")
            layer.transform = CATransform3DIdentity
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.07
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.animator().alphaValue = 0
            } completionHandler: {
                DispatchQueue.main.async { completion() }
            }
            return
        }
        let startTransform = layer.presentation()?.transform ?? layer.transform
        let endTransform = centeredTransform(scale: 0.96, translateY: -4)
        layer.removeAnimation(forKey: "oviaTransform")
        layer.transform = endTransform
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: startTransform)
        shrink.toValue = NSValue(caTransform3D: endTransform)
        shrink.duration = 0.10
        shrink.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1.0)
        shrink.isRemovedOnCompletion = true
        layer.add(shrink, forKey: "oviaTransform")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.09
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            DispatchQueue.main.async {
                if let self, self.transformToken == token {
                    self.glassContainer.layer?.removeAnimation(forKey: "oviaTransform")
                    self.glassContainer.layer?.transform = CATransform3DIdentity
                }
                completion()
            }
        }
    }

    func applyInteractiveDismissProgress(_ progress: CGFloat) {
        transformToken += 1
        let clamped = max(0, min(1, progress))
        guard let layer = glassContainer.layer else { return }
        layer.removeAnimation(forKey: "oviaTransform")
        layer.transform = centeredTransform(scale: 1.0 - 0.04 * clamped, translateY: -4 * clamped)
        alphaValue = 1.0 - 0.45 * clamped
    }

    func cancelInteractiveDismiss(motion: Bool) {
        transformToken += 1
        let token = transformToken
        guard let layer = glassContainer.layer else {
            alphaValue = 1
            return
        }
        guard motion else {
            layer.removeAnimation(forKey: "oviaTransform")
            layer.transform = CATransform3DIdentity
            alphaValue = 1
            if hasShadow { invalidateShadow() }
            return
        }
        let startTransform = layer.presentation()?.transform ?? layer.transform
        layer.removeAnimation(forKey: "oviaTransform")
        layer.transform = CATransform3DIdentity
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = NSValue(caTransform3D: startTransform)
        spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        spring.mass = 1.0
        spring.stiffness = 620
        spring.damping = 44
        spring.duration = min(0.16, spring.settlingDuration)
        layer.add(spring, forKey: "oviaTransform")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.transformToken == token, self.hasShadow { self.invalidateShadow() }
            }
        }
    }

    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true {
            close()
        }
    }

    override func miniaturize(_ sender: Any?) {
        super.miniaturize(sender)
    }

    override func zoom(_ sender: Any?) {
        guard let screen = screen ?? Windows.display as NSScreen? else { return }
        let visible = screen.visibleFrame
        let isZoomed = abs(frame.width - visible.width) < 4 && abs(frame.height - visible.height) < 4
        if isZoomed {
            let targetW = min(960, visible.width * 0.84)
            let targetH = min(680, visible.height * 0.83)
            let target = CGRect(x: visible.midX - targetW / 2, y: visible.midY - targetH / 2, width: targetW, height: targetH)
            setFrame(target, display: true, animate: true)
        } else {
            setFrame(visible, display: true, animate: true)
        }
    }
}

@MainActor
final class GlassWindowShellView: NSView {
    override var acceptsFirstResponder: Bool { true }
    var cornerRadius: CGFloat = 36 {
        didSet { applyCornerRadius() }
    }
    var showTrafficLights: Bool = true {
        didSet { trafficLights.isHidden = !showTrafficLights }
    }

    private let glassView: NSGlassEffectView
    private let fallbackView = NSView()
    private let contentHost = NSView()
    private let trafficLights = TrafficLightsView()
    private let resizeOverlay = WindowResizeEdgeView()
    private var material = 0
    private var tintOpacity = 0.25
    private var accessibilityToken: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        glassView = NSGlassEffectView(frame: NSRect(origin: .zero, size: frameRect.size))
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true

        glassView.style = .regular
        glassView.cornerRadius = cornerRadius
        glassView.autoresizingMask = [.width, .height]
        glassView.frame = bounds
        glassView.contentView = contentHost

        fallbackView.wantsLayer = true
        fallbackView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        fallbackView.layer?.cornerCurve = .continuous
        fallbackView.layer?.cornerRadius = cornerRadius
        fallbackView.layer?.masksToBounds = true
        fallbackView.autoresizingMask = [.width, .height]
        fallbackView.frame = bounds

        contentHost.wantsLayer = true
        contentHost.layer?.cornerCurve = .continuous
        contentHost.layer?.cornerRadius = cornerRadius
        contentHost.layer?.masksToBounds = true
        contentHost.autoresizingMask = [.width, .height]

        resizeOverlay.autoresizingMask = [.width, .height]
        resizeOverlay.frame = bounds

        addSubview(glassView)
        addSubview(resizeOverlay)
        addSubview(trafficLights)

        applyTransparencyMode()
        accessibilityToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyTransparencyMode() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let accessibilityToken {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityToken)
        }
    }

    func attach(to window: NSWindow) {
        trafficLights.attach(to: window)
        resizeOverlay.targetWindow = window
    }

    var contentHostView: NSView { contentHost }

    func setHostedContent(_ view: NSView?) {
        contentHost.subviews.forEach { $0.removeFromSuperview() }
        guard let view else { return }
        if contentHost.superview === fallbackView {
            contentHost.translatesAutoresizingMaskIntoConstraints = true
            contentHost.autoresizingMask = [.width, .height]
        }
        contentHost.frame = bounds
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.width, .height]
        view.frame = contentHost.bounds
        contentHost.addSubview(view)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        glassView.frame = bounds
        fallbackView.frame = bounds
        if contentHost.superview === fallbackView {
            contentHost.translatesAutoresizingMaskIntoConstraints = true
            contentHost.autoresizingMask = [.width, .height]
            contentHost.frame = bounds
        }
        for sub in contentHost.subviews {
            sub.frame = contentHost.bounds
        }
        resizeOverlay.frame = bounds
        // Keep the window controls anchored independently of the search capsule.
        let lightsSize = trafficLights.intrinsicSize
        let lightsCenterY = bounds.height - 30
        trafficLights.frame = NSRect(x: 23, y: lightsCenterY - lightsSize.height * 0.5,
                                     width: lightsSize.width, height: lightsSize.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func refreshAppearance() {
        applyAppearance()
        if !fallbackView.isHidden || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                fallbackView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
        }
        window?.invalidateShadow()
    }

    func updateAppearance(material: Int, tintOpacity: Double) {
        self.material = material
        self.tintOpacity = tintOpacity
        applyTransparencyMode()
    }

    private func applyTransparencyMode() {
        applyTransparencyMode(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
    }

    func applyTransparencyMode(reduced: Bool) {
        glassView.isHidden = reduced
        // Ensure contentHost stays mounted inside the active backing view with exact frame,
        // and detach fallbackView completely when Liquid Glass is active.
        if reduced {
            if fallbackView.superview !== self {
                fallbackView.frame = bounds
                addSubview(fallbackView, positioned: .below, relativeTo: glassView)
            }
            fallbackView.isHidden = false
            if contentHost.superview !== fallbackView {
                glassView.contentView = nil
                contentHost.removeFromSuperview()
                contentHost.translatesAutoresizingMaskIntoConstraints = true
                contentHost.autoresizingMask = [.width, .height]
                contentHost.frame = bounds
                fallbackView.addSubview(contentHost)
            } else {
                contentHost.translatesAutoresizingMaskIntoConstraints = true
                contentHost.autoresizingMask = [.width, .height]
                contentHost.frame = bounds
            }
            for sub in contentHost.subviews {
                sub.frame = contentHost.bounds
            }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                fallbackView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            }
        } else {
            fallbackView.isHidden = true
            fallbackView.removeFromSuperview()
            if glassView.contentView !== contentHost {
                contentHost.removeFromSuperview()
                contentHost.translatesAutoresizingMaskIntoConstraints = true
                contentHost.autoresizingMask = [.width, .height]
                contentHost.frame = bounds
                glassView.contentView = contentHost
            }
            for sub in contentHost.subviews {
                sub.frame = contentHost.bounds
            }
        }
        applyCornerRadius()
        applyAppearance()
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateShadow()
    }

    private func applyCornerRadius() {
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        glassView.cornerRadius = cornerRadius
        fallbackView.layer?.cornerRadius = cornerRadius
        contentHost.layer?.cornerRadius = cornerRadius
        needsDisplay = true
    }

    var activeGlassStyle: NSGlassEffectView.Style { glassView.style }
    var activeGlassTintAlpha: CGFloat { glassView.tintColor?.alphaComponent ?? 0 }

    private func applyAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            switch material {
            case 1: // Transparent
                glassView.style = .clear
                glassView.tintColor = nil
            case 2: // Light blur
                glassView.style = .regular
                glassView.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(isDark ? 0.08 : 0.10)
            case 3: // Standard blur
                glassView.style = .regular
                glassView.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(isDark ? 0.16 : 0.20)
            case 4: // Strong blur
                glassView.style = .regular
                glassView.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(isDark ? 0.28 : 0.34)
            case 5: // Custom
                glassView.style = .regular
                glassView.tintColor = tintOpacity <= 0.01 ? nil : NSColor.windowBackgroundColor.withAlphaComponent(tintOpacity)
            default: // Adaptive
                glassView.style = .regular
                glassView.tintColor = nil
            }
        }
    }
}

/// Hosts genuine AppKit standard traffic-light buttons inside a borderless glass window.
@MainActor
final class TrafficLightsView: NSView {
    private var closeBtn: NSButton?
    private var minBtn: NSButton?
    private var zoomBtn: NSButton?
    private var tracking: NSTrackingArea?

    let intrinsicSize = NSSize(width: 56, height: 16)

    func attach(to window: NSWindow) {
        subviews.forEach { $0.removeFromSuperview() }
        let specs: [(NSWindow.ButtonType, Selector, CGFloat)] = [
            (.closeButton, #selector(handleClose), 0),
            (.miniaturizeButton, #selector(handleMinimize), 20),
            (.zoomButton, #selector(handleZoom), 40)
        ]
        for (type, action, x) in specs {
            if let btn = NSWindow.standardWindowButton(type, for: .titled) {
                btn.target = self
                btn.action = action
                btn.frame = NSRect(x: x, y: (intrinsicSize.height - btn.frame.height) / 2,
                                   width: btn.frame.width, height: btn.frame.height)
                addSubview(btn)
                switch type {
                case .closeButton: closeBtn = btn
                case .miniaturizeButton: minBtn = btn
                case .zoomButton: zoomBtn = btn
                default: break
                }
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds.insetBy(dx: -4, dy: -4),
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        for btn in [closeBtn, minBtn, zoomBtn].compactMap({ $0 }) {
            btn.isHighlighted = false
            btn.needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        for btn in [closeBtn, minBtn, zoomBtn].compactMap({ $0 }) {
            btn.needsDisplay = true
        }
    }

    @objc private func handleClose() { window?.performClose(nil) }
    @objc private func handleMinimize() { window?.miniaturize(nil) }
    @objc private func handleZoom() { window?.zoom(nil) }
}

/// 8-direction invisible edge & corner hit regions driving native window resizing
/// with official macOS 15+ frameResize cursors.
@MainActor
final class WindowResizeEdgeView: NSView {
    weak var targetWindow: NSWindow?
    private let edgeThickness: CGFloat = 14
    private let cornerSize: CGFloat = 40
    private let topLeftCornerSize: CGFloat = 32
    private var tracking: NSTrackingArea?

    private enum Region: Equatable {
        case top, bottom, left, right
        case topLeft, topRight, bottomLeft, bottomRight

        var cursor: NSCursor {
            let pos: NSCursor.FrameResizePosition
            switch self {
            case .top: pos = .top
            case .bottom: pos = .bottom
            case .left: pos = .left
            case .right: pos = .right
            case .topLeft: pos = .topLeft
            case .topRight: pos = .topRight
            case .bottomLeft: pos = .bottomLeft
            case .bottomRight: pos = .bottomRight
            }
            return NSCursor.frameResize(position: pos, directions: .all)
        }
    }

    private var activeRegion: Region?
    private var initialMouse = NSPoint.zero
    private var initialFrame = NSRect.zero

    private func trafficLightsExclusionRect() -> NSRect {
        NSRect(x: 23, y: bounds.height - 39, width: 60, height: 18)
    }

    private func regionRects() -> [(Region, NSRect)] {
        let w = bounds.width, h = bounds.height
        let c = cornerSize
        let tl = topLeftCornerSize
        let t = edgeThickness
        return [
            (.topLeft, NSRect(x: 0, y: h - tl, width: tl, height: tl)),
            (.topRight, NSRect(x: w - c, y: h - c, width: c, height: c)),
            (.bottomLeft, NSRect(x: 0, y: 0, width: c, height: c)),
            (.bottomRight, NSRect(x: w - c, y: 0, width: c, height: c)),
            (.top, NSRect(x: tl, y: h - t, width: max(0, w - tl - c), height: t)),
            (.bottom, NSRect(x: c, y: 0, width: max(0, w - 2 * c), height: t)),
            (.left, NSRect(x: 0, y: c, width: t, height: max(0, h - c - tl))),
            (.right, NSRect(x: w - t, y: c, width: t, height: max(0, h - 2 * c)))
        ]
    }

    private func region(at p: NSPoint) -> Region? {
        if trafficLightsExclusionRect().contains(p) { return nil }
        for (region, rect) in regionRects() where rect.contains(p) {
            return region
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if activeRegion == nil && InternalDragBridge.shared.isDraggingActive {
            return nil
        }
        let local = convert(point, from: superview)
        guard bounds.contains(local), region(at: local) != nil else { return nil }
        return self
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) {
        if activeRegion == nil && InternalDragBridge.shared.isDraggingActive { return }
        let local = convert(event.locationInWindow, from: nil)
        if let r = region(at: local) {
            r.cursor.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if activeRegion == nil && InternalDragBridge.shared.isDraggingActive { return }
        let local = convert(event.locationInWindow, from: nil)
        if let r = region(at: local) {
            r.cursor.set()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        window?.invalidateCursorRects(for: self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { window?.invalidateCursorRects(for: self) }
    }

    override func resetCursorRects() {
        discardCursorRects()
        let exclusion = trafficLightsExclusionRect()
        for (region, rect) in regionRects() {
            if region == .topLeft {
                // Split top-left resize cursor into an L-shape excluding the traffic-light hit box.
                let leftW = max(0, min(rect.width, exclusion.minX - rect.minX))
                if leftW > 0 {
                    addCursorRect(NSRect(x: rect.minX, y: rect.minY, width: leftW, height: rect.height),
                                  cursor: region.cursor)
                }
                let topY = max(rect.minY, exclusion.maxY)
                let topH = max(0, rect.maxY - topY)
                let topW = max(0, rect.maxX - exclusion.minX)
                if topW > 0 && topH > 0 {
                    addCursorRect(NSRect(x: exclusion.minX, y: topY, width: topW, height: topH),
                                  cursor: region.cursor)
                }
            } else {
                addCursorRect(rect, cursor: region.cursor)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window = targetWindow ?? self.window else { return }
        let local = convert(event.locationInWindow, from: nil)
        guard let r = region(at: local) else { return }
        activeRegion = r
        initialMouse = window.convertPoint(toScreen: event.locationInWindow)
        initialFrame = window.frame
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = targetWindow ?? self.window, let r = activeRegion else { return }
        let current = window.convertPoint(toScreen: event.locationInWindow)
        let dx = current.x - initialMouse.x
        let dy = current.y - initialMouse.y
        var next = initialFrame
        let minW = max(320, window.minSize.width)
        let minH = max(240, window.minSize.height)
        let maxW = window.maxSize.width > 0 ? window.maxSize.width : 10000
        let maxH = window.maxSize.height > 0 ? window.maxSize.height : 10000

        func clampWidth(_ w: CGFloat) -> CGFloat { min(maxW, max(minW, w)) }
        func clampHeight(_ h: CGFloat) -> CGFloat { min(maxH, max(minH, h)) }

        switch r {
        case .right, .topRight, .bottomRight:
            next.size.width = clampWidth(initialFrame.width + dx)
        case .left, .topLeft, .bottomLeft:
            let w = clampWidth(initialFrame.width - dx)
            next.origin.x = initialFrame.maxX - w
            next.size.width = w
        default: break
        }

        switch r {
        case .top, .topLeft, .topRight:
            next.size.height = clampHeight(initialFrame.height + dy)
        case .bottom, .bottomLeft, .bottomRight:
            let h = clampHeight(initialFrame.height - dy)
            next.origin.y = initialFrame.maxY - h
            next.size.height = h
        default: break
        }

        window.setFrame(window.backingAlignedRect(next, options: .alignAllEdgesNearest), display: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard let window = targetWindow ?? self.window, activeRegion != nil else { return }
        activeRegion = nil
        window.delegate?.windowDidEndLiveResize?(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
    }
}

extension NSWindow {
    func installContent(_ view: NSView?) {
        if let glass = self as? GlassWindow {
            glass.glassContainer.setHostedContent(view)
        } else if self is LauncherPanel, let host = contentView as? QuickPanelHostView {
            host.setHostedContent(view)
        } else {
            contentView = view
        }
    }
}

@MainActor
enum Windows {
    static var display: NSScreen {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    static func make(_ mode: Mode, frame: CGRect, title: String = "OVIA", showTrafficLights: Bool = true) -> NSWindow {
        let w: NSWindow
        if mode == .window {
            let glass = GlassWindow(contentRect: frame, title: title, showTrafficLights: showTrafficLights)
            glass.minSize = NSSize(width: 640, height: 500)
            w = glass
        } else {
            let p = LauncherPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            p.routesFullScreenScrollWheel = (mode == .full)
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.level = mode == .quick ? .popUpMenu : .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.hasShadow = false
            p.title = title
            p.isReleasedWhenClosed = false
            p.isRestorable = false
            p.tabbingMode = .disallowed
            p.isMovable = false
            p.isMovableByWindowBackground = false
            p.isOpaque = false
            p.backgroundColor = .clear
            let host = QuickPanelHostView(frame: NSRect(origin: .zero, size: frame.size))
            host.autoresizingMask = [.width, .height]
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.clear.cgColor
            host.layer?.isOpaque = false
            p.contentView = host
            p.setFrame(frame, display: false)
            p.resetSetFrameCallCount()
            w = p
        }
        return w
    }
}

struct Backdrop: NSViewRepresentable {
    var style = 0
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.alphaValue = 1.0
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.blendingMode = .behindWindow
        view.state = .active
        view.alphaValue = 1.0
        switch style {
        case 1: view.material = .underWindowBackground
        case 2: view.material = .sidebar
        case 3: view.material = .popover
        case 4: view.material = .hudWindow
        case 5: view.material = .menu
        default: view.material = .fullScreenUI
        }
    }
}

enum Brand {
    /// Extracts the highest-resolution representation from OVIA.icns (1024px/512px) and
    /// resamples with high-quality interpolation to crisp exact Retina pixel dimensions.
    static func appIcon(points: CGFloat, scale: CGFloat) -> CGImage? {
        let sourceImage: NSImage
        if let url = Bundle.main.url(forResource: "OVIA", withExtension: "icns"),
           let bundled = NSImage(contentsOf: url) {
            sourceImage = bundled
        } else if let appIcon = NSApp.applicationIconImage {
            sourceImage = appIcon
        } else {
            return nil
        }
        let targetPx = max(64, Int(ceil(points * max(1, scale))))
        let bestRep = sourceImage.representations.max { $0.pixelsWide < $1.pixelsWide }
        var rect = CGRect(x: 0, y: 0, width: bestRep?.pixelsWide ?? 1024, height: bestRep?.pixelsHigh ?? 1024)
        guard let sourceCG = sourceImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            return nil
        }
        guard let ctx = CGContext(
            data: nil,
            width: targetPx,
            height: targetPx,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return sourceCG }
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.draw(sourceCG, in: CGRect(x: 0, y: 0, width: targetPx, height: targetPx))
        return ctx.makeImage() ?? sourceCG
    }
}
