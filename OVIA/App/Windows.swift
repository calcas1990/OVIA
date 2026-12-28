import SwiftUI
import AppKit

enum Mode: String, Codable, CaseIterable { case full, window, quick }

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Keep the transparent shadow halo gutter un-clamped near screen edges and Dock.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Borderless resizable window that renders a single continuous Liquid Glass
/// rounded-rect shell (32–40pt radius) with real system traffic lights seated
/// cleanly inside the glass surface and full 8-direction native resize edges.
@MainActor
final class GlassWindow: NSWindow {
    let glassContainer = GlassWindowShellView()

    private var lastShadowSize: CGSize = .zero

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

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
        updateCornerRadius()
        lastShadowSize = frame.size
        invalidateShadow()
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

    func setHostedContent(_ view: NSView?) {
        contentHost.subviews.forEach { $0.removeFromSuperview() }
        guard let view else { return }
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
        contentHost.frame = bounds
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
        applyAppearance()
        window?.invalidateShadow()
    }

    func updateAppearance(material: Int, tintOpacity: Double) {
        self.material = material
        self.tintOpacity = tintOpacity
        applyTransparencyMode()
    }

    private func applyTransparencyMode() {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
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
                contentHost.frame = bounds
                fallbackView.addSubview(contentHost)
            }
            fallbackView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        } else {
            fallbackView.isHidden = true
            fallbackView.removeFromSuperview()
            if glassView.contentView !== contentHost {
                contentHost.removeFromSuperview()
                contentHost.frame = bounds
                glassView.contentView = contentHost
            }
        }
        applyCornerRadius()
        applyAppearance()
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

    private func applyAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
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
    private let edgeThickness: CGFloat = 11
    private let cornerSize: CGFloat = 25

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

    private func regionRects() -> [(Region, NSRect)] {
        let w = bounds.width, h = bounds.height
        let c = cornerSize
        let t = edgeThickness
        return [
            (.topLeft, NSRect(x: 0, y: h - c, width: c, height: c)),
            (.topRight, NSRect(x: w - c, y: h - c, width: c, height: c)),
            (.bottomLeft, NSRect(x: 0, y: 0, width: c, height: c)),
            (.bottomRight, NSRect(x: w - c, y: 0, width: c, height: c)),
            (.top, NSRect(x: c, y: h - t, width: max(0, w - 2 * c), height: t)),
            (.bottom, NSRect(x: c, y: 0, width: max(0, w - 2 * c), height: t)),
            (.left, NSRect(x: 0, y: c, width: t, height: max(0, h - 2 * c))),
            (.right, NSRect(x: w - t, y: c, width: t, height: max(0, h - 2 * c)))
        ]
    }

    private func region(at p: NSPoint) -> Region? {
        for (region, rect) in regionRects() where rect.contains(p) {
            return region
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local), region(at: local) != nil else { return nil }
        return self
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
        for (region, rect) in regionRects() {
            addCursorRect(rect, cursor: region.cursor)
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
            p.hidesOnDeactivate = false
            p.isFloatingPanel = true
            p.level = mode == .quick ? .popUpMenu : .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.hasShadow = false
            p.title = title
            p.isReleasedWhenClosed = false
            p.isRestorable = false
            p.tabbingMode = .disallowed
            p.isOpaque = false
            p.backgroundColor = .clear
            p.setFrame(frame, display: false)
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
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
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
    static let wordmark: NSImage = {
        guard let file = Bundle.main.url(forResource: "OVIA-Rounded-Ink", withExtension: "png"),
              let image = NSImage(contentsOf: file) else { return NSImage() }
        return image
    }()
}
