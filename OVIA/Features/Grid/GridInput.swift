import AppKit
import SwiftUI

extension Notification.Name {
    static let oviaGridKey = Notification.Name("OVIAGridKey")
}

/// Process-local bridge carrying active in-app drag IDs across SwiftUI `.onDrag`
/// and AppKit `NSDraggingSession` without depending on fragile `draggingSource` or
/// lazy `NSItemProvider` pasteboard timing. External apps can never populate this.
@MainActor
final class InternalDragBridge {
    static let shared = InternalDragBridge()
    private(set) var activeIDs: [UUID] = []
    var isLocalDragging = false

    var isDraggingActive: Bool {
        isLocalDragging || !activeIDs.isEmpty
    }

    func begin(ids: [UUID]) {
        activeIDs = ids
    }

    func clear() {
        activeIDs = []
    }
}

struct GridDrop: Equatable {
    var hit: GridHit
    var group: Bool
    var groupHover: Bool = false
    var ids: [UUID]
    var folderID = UUID()
    var externalFileCount: Int = 0
}

/// One native input surface per page/folder. Uses pure transparent app icons for
/// local floating drags (zero cell backdrop, zero blue box, zero source ghost)
/// and clean NSDraggingSession only when crossing window or folder boundaries.
struct GridInput: NSViewRepresentable {
    var metrics: GridMetrics
    var items: [Tile]
    var pageIndex: Int
    var reduced: Bool
    var caption: (Tile) -> String
    var fontSize: Double
    var quick: Bool
    var canCrossWindowDrag: Bool = false
    var showQuickRemoveBadges: Bool = false
    var locked: Bool
    var obscured: Bool
    var grouping: Bool
    var insideFolderID: UUID?
    var folders: Set<UUID>
    var selection: [UUID]
    var dragImage: (Tile, CGFloat) -> NSImage?
    var tap: (Int?, NSEvent.ModifierFlags) -> Void
    var key: (Int) -> Bool
    var canTurnEdge: (Int) -> Bool = { _ in true }
    var pageBy: (Int) -> Void
    var offset: (CGFloat, CGFloat) -> Void
    var press: (UUID?) -> Void
    var hover: (UUID?) -> Void
    var badgePress: (UUID?) -> Void = { _ in }
    var badgeHover: (UUID?) -> Void = { _ in }
    var removeQuickItem: (UUID) -> Void = { _ in }
    var jiggle: (Bool) -> Void
    var lifted: ([UUID]) -> Void
    var preview: (GridDrop?) -> Void
    var exitFolder: (UUID, [UUID]) -> Void
    var finishFolderExit: ((Bool) -> Void)? = nil
    var pinchDismiss: () -> Void
    var commit: (GridDrop, [URL]) -> Void

    func makeNSView(context: Context) -> InputView { InputView(self) }
    func updateNSView(_ view: InputView, context: Context) { view.config = self }

    final class InputView: NSView, NSDraggingSource {
        var config: GridInput {
            didSet {
                if config.pageIndex != oldValue.pageIndex {
                    handlePageIndexChanged()
                }
            }
        }
        private var down: NSEvent?
        private var pressed: UUID?
        private var pressedBadge: UUID?
        private var longPress: DispatchWorkItem?
        private var keys: Any?
        private var dragScrollMonitor: Any?
        private weak var lastHandledDragScrollEvent: NSEvent?
        private var tracking: NSTrackingArea?
        private var swipe = GridSwipe()
        private var dragWheel = GridDragWheel()
        private var dwell = GridHover()
        private var tracker = DragStateTracker()
        private var dragged: [UUID] = []
        private var urls: [URL] = []
        private var target: GridDrop?
        private var inSession = false
        private var floating: NSView?
        private var dragIcon: NSImageView?
        private var grabOffset = CGPoint.zero
        private var dwellTimer: Timer?
        private var crossDragEdgeTimer: Timer?
        private var lastPoint = CGPoint.zero
        private var originPage: Int?
        private var candidateID = UUID()
        private weak var receivingFolder: InputView?
        private weak var receivingMainGrid: InputView?
        private var previewPoint: CGPoint?
        private var trackingSwipe = false
        private var verticalSwipe = false
        private var pendingSwipeDX: CGFloat = 0
        private var pendingSwipeDY: CGFloat = 0

        static func resetInteraction(in view: NSView?) {
            guard let view else { return }
            _ = cancel(in: view)
            if let input = view as? InputView {
                input.pressedBadge = nil
                input.config.badgePress(nil)
                input.config.badgeHover(nil)
                input.config.jiggle(false)
            }
            for sub in view.subviews {
                resetInteraction(in: sub)
            }
        }

        static func cancel(in view: NSView?) -> Bool {
            guard let view else { return false }
            if let input = view as? InputView, input.floating != nil || input.inSession {
                if input.inSession { return false }
                input.tracker.cancel()
                if let mainGrid = input.receivingMainGrid {
                    mainGrid.clearDrop()
                    input.receivingMainGrid = nil
                    input.config.finishFolderExit?(false)
                }
                input.restorePage()
                input.finishLocal()
                input.config.lifted([])
                input.config.jiggle(false)
                input.clearDrop()
                return true
            }
            return view.subviews.contains { cancel(in: $0) }
        }

        private static let acceptedDragTypes: [NSPasteboard.PasteboardType] = [
            .string,
            .fileURL,
            NSPasteboard.PasteboardType("public.plain-text"),
            NSPasteboard.PasteboardType("public.text")
        ]

        init(_ config: GridInput) {
            self.config = config
            super.init(frame: .zero)
            registerForDraggedTypes(Self.acceptedDragTypes)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        var hasActiveDragScrollMonitor: Bool { dragScrollMonitor != nil }

        deinit {
            if let keys { NSEvent.removeMonitor(keys) }
            if let dragScrollMonitor { NSEvent.removeMonitor(dragScrollMonitor) }
            dwellTimer?.invalidate()
            crossDragEdgeTimer?.invalidate()
        }

        private func startCrossDragEdgeTimerIfNeeded() {
            guard !config.quick, floating == nil, crossDragEdgeTimer == nil else { return }
            let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.floating == nil, (!self.dragged.isEmpty || !self.urls.isEmpty),
                          self.window?.isVisible == true else {
                        timer.invalidate()
                        if self?.crossDragEdgeTimer === timer { self?.crossDragEdgeTimer = nil }
                        return
                    }
                    self.updateTarget(at: self.lastPoint)
                }
            }
            crossDragEdgeTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func stopCrossDragEdgeTimer() {
            crossDragEdgeTimer?.invalidate()
            crossDragEdgeTimer = nil
        }

        private func installDragScrollMonitor() {
            guard !config.quick, dragScrollMonitor == nil else { return }
            dragWheel.reset()
            dragScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                if self.handleDragScrollWheel(event) {
                    return nil
                }
                return event
            }
        }

        private func removeDragScrollMonitor() {
            if let dragScrollMonitor {
                NSEvent.removeMonitor(dragScrollMonitor)
                self.dragScrollMonitor = nil
            }
            dragWheel.reset()
            lastHandledDragScrollEvent = nil
        }

        private func handlePageIndexChanged() {
            guard !config.quick else { return }
            guard floating != nil || !dragged.isEmpty else { return }
            tracker.reset()
            receivingFolder?.clearDrop()
            receivingFolder = nil
            previewPoint = nil
            target = nil
            let expectedPage = config.pageIndex
            DispatchQueue.main.async { [weak self] in
                guard let self, self.config.pageIndex == expectedPage else { return }
                if (self.floating != nil && self.receivingMainGrid == nil) || !self.dragged.isEmpty {
                    self.updateTarget(at: self.lastPoint, allowEdgeTurn: false)
                }
            }
        }

        @discardableResult
        private func handleDragScrollWheel(_ event: NSEvent) -> Bool {
            if let mainGrid = receivingMainGrid {
                return mainGrid.handleDragScrollWheel(event)
            }
            guard !config.quick,
                  let window = self.window,
                  (event.window == nil || event.window === window),
                  (floating != nil || (!dragged.isEmpty && target != nil)) else {
                return false
            }
            if lastHandledDragScrollEvent === event {
                return true
            }
            lastHandledDragScrollEvent = event
            let now = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
            let isTrackpad = event.hasPreciseScrollingDeltas && !event.phase.isEmpty
            let step = dragWheel.step(
                dx: event.scrollingDeltaX,
                dy: event.scrollingDeltaY,
                began: event.phase.contains(.began),
                endedOrCancelled: event.phase.contains(.ended) || event.phase.contains(.cancelled),
                isMomentum: !event.momentumPhase.isEmpty,
                isTrackpadGesture: isTrackpad,
                now: now
            )
            if step != 0 {
                dwell.reset()
                tracker.reset()
                config.pageBy(step)
            }
            return true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
            NotificationCenter.default.removeObserver(self, name: .oviaGridKey, object: nil)
            guard let window else {
                longPress?.cancel()
                dwellTimer?.invalidate()
                stopCrossDragEdgeTimer()
                removeDragScrollMonitor()
                pressedBadge = nil
                config.badgePress(nil)
                config.badgeHover(nil)
                if floating != nil {
                    InternalDragBridge.shared.isLocalDragging = false
                }
                receivingMainGrid?.clearDrop()
                receivingMainGrid = nil
                floating?.removeFromSuperview()
                floating = nil
                dragIcon = nil
                originPage = nil
                tracker.reset()
                config.lifted([])
                config.jiggle(false)
                return
            }
            NotificationCenter.default.addObserver(self, selector: #selector(forwardedKey),
                                                   name: .oviaGridKey, object: window)
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      !self.inSession, self.floating == nil, !self.config.obscured else { return event }
                let textView = window.firstResponder as? NSTextView
                if let textView, textView.hasMarkedText() { return event }
                let modifiers = event.modifierFlags.intersection([.command, .option, .control])
                if modifiers == .command && !self.config.quick && (event.keyCode == 123 || event.keyCode == 124) {
                    if textView == nil || textView?.string.isEmpty == true {
                        self.config.pageBy(event.keyCode == 123 ? -1 : 1)
                        return nil
                    }
                    return event
                }
                guard textView == nil, modifiers.isEmpty else { return event }
                return self.config.key(Int(event.keyCode)) ? nil : event
            }
        }

        @objc private func forwardedKey(_ notification: Notification) {
            guard !config.obscured, let code = notification.userInfo?["key"] as? Int else { return }
            _ = config.key(code)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent, event.type == .rightMouseDown ||
                (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) { return nil }
            return super.hitTest(point)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseMoved,
                .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        private func quickScrollView() -> NSScrollView? {
            guard config.quick, let root = window?.contentView else { return nil }
            func find(in view: NSView) -> NSScrollView? {
                if let sv = view as? NSScrollView { return sv }
                for child in view.subviews {
                    if let found = find(in: child) { return found }
                }
                return nil
            }
            return find(in: root)
        }

        private var quickScrollOffsetY: CGFloat {
            guard config.quick, let sv = quickScrollView(), let doc = sv.documentView else { return 0 }
            let clip = sv.contentView.bounds
            if doc.isFlipped {
                return max(0, clip.origin.y)
            }
            let maxOriginY = max(0, doc.bounds.height - clip.height)
            return max(0, maxOriginY - clip.origin.y)
        }

        private func isWithinQuickVisibleViewport(_ locationInWindow: NSPoint) -> Bool {
            guard config.quick, quickScrollView() != nil else { return true }
            let raw = convert(locationInWindow, from: nil)
            return raw.y >= 6 && raw.y <= max(6, bounds.height - 14)
        }

        private func gridPoint(fromWindow locationInWindow: NSPoint) -> CGPoint {
            var point = convert(locationInWindow, from: nil)
            point.y += quickScrollOffsetY
            return point
        }

        private func tileIndex(_ event: NSEvent) -> Int? {
            guard isWithinQuickVisibleViewport(event.locationInWindow) else { return nil }
            let point = gridPoint(fromWindow: event.locationInWindow)
            let m = config.metrics
            let index = m.hit(point).index
            let center = m.iconCenter(index)
            guard !config.obscured, config.items.indices.contains(index), !config.items[index].isGap,
                  abs(point.y - center.y - m.caption * 0.5) < (m.icon + m.caption) * 0.5 + 4
            else { return nil }
            var halfWidth = m.icon * 0.5 + 5
            if m.caption > 0 && point.y > center.y + m.icon * 0.5 {
                let name = config.caption(config.items[index]) as NSString
                let width = name.size(withAttributes: [.font: NSFont.systemFont(ofSize: config.fontSize)]).width
                halfWidth = min(m.width * 0.5 - 1, width * 0.5 + 5)
            }
            return abs(point.x - center.x) <= halfWidth ? index : nil
        }

        func quickRemoveBadgeCenter(for index: Int) -> CGPoint {
            let m = config.metrics
            let c = m.iconCenter(index)
            let inset = QuickOrganizeBadge.cornerCenterInset
            return CGPoint(x: c.x + m.icon * 0.5 - inset, y: c.y - m.icon * 0.5 + inset)
        }

        func quickRemoveBadgeIndex(at point: CGPoint, extraTolerance: CGFloat = 0) -> Int? {
            guard config.showQuickRemoveBadges, !config.locked, !config.obscured else { return nil }
            let halfHit = QuickOrganizeBadge.hitTargetSize * 0.5 + extraTolerance
            var bestIndex: Int?
            var bestDist = CGFloat.greatestFiniteMagnitude
            for i in config.items.indices where !config.items[i].isGap {
                let bc = quickRemoveBadgeCenter(for: i)
                if abs(point.x - bc.x) <= halfHit && abs(point.y - bc.y) <= halfHit {
                    let d = hypot(point.x - bc.x, point.y - bc.y)
                    if d < bestDist {
                        bestDist = d
                        bestIndex = i
                    }
                }
            }
            return bestIndex
        }

        override func mouseMoved(with event: NSEvent) {
            guard isWithinQuickVisibleViewport(event.locationInWindow) else {
                config.badgeHover(nil)
                config.hover(nil)
                return
            }
            let pt = gridPoint(fromWindow: event.locationInWindow)
            if let badgeIdx = quickRemoveBadgeIndex(at: pt) {
                config.badgeHover(config.items[badgeIdx].id)
                config.hover(nil)
                return
            }
            config.badgeHover(nil)
            config.hover(tileIndex(event).map { config.items[$0].id })
        }

        override func mouseExited(with event: NSEvent) {
            config.badgeHover(nil)
            config.hover(nil)
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            down = event
            let pt = gridPoint(fromWindow: event.locationInWindow)
            if isWithinQuickVisibleViewport(event.locationInWindow),
               let badgeIdx = quickRemoveBadgeIndex(at: pt) {
                let badgeID = config.items[badgeIdx].id
                pressedBadge = badgeID
                pressed = nil
                config.press(nil)
                config.badgePress(badgeID)
                return
            }
            pressedBadge = nil
            config.badgePress(nil)
            guard let index = tileIndex(event) else {
                if config.quick {
                    // Expanded Mode panels are strictly locked in place and never manually dragged;
                    // empty taps only clear selection or handle non-editing blank action.
                    down = nil
                    if !config.obscured {
                        config.tap(nil, event.modifierFlags)
                    }
                    return
                }
                if !config.obscured && config.insideFolderID == nil &&
                    window?.styleMask.contains(.resizable) == true {
                    down = nil
                    config.tap(nil, event.modifierFlags)
                    window?.performDrag(with: event)
                }
                return
            }
            let id = config.items[index].id
            pressed = id
            tracker.beginPress(id)
            config.press(pressed)
            guard !config.locked else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, NSEvent.pressedMouseButtons & 1 == 1, self.pressed == id else { return }
                self.tracker.enterLongPress(id)
                self.config.jiggle(true)
                self.lift()
            }
            longPress = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: work)
        }

        override func mouseDragged(with event: NSEvent) {
            if let activeBadge = pressedBadge {
                if !config.locked,
                   let down,
                   hypot(event.locationInWindow.x - down.locationInWindow.x,
                         event.locationInWindow.y - down.locationInWindow.y) >= 6 {
                    // Pulling >= 6pt seamlessly transitions from `-` badge press into tile dragging!
                    pressedBadge = nil
                    config.badgePress(nil)
                    config.badgeHover(nil)
                    pressed = activeBadge
                    tracker.beginPress(activeBadge)
                    config.press(activeBadge)
                    lift()
                    track(event)
                    return
                }
                let pt = gridPoint(fromWindow: event.locationInWindow)
                let stillOnBadge = quickRemoveBadgeIndex(at: pt, extraTolerance: 4)
                    .map { config.items[$0].id == activeBadge } ?? false
                config.badgePress(stillOnBadge ? activeBadge : nil)
                return
            }
            if floating != nil { track(event); return }
            guard let down, hypot(event.locationInWindow.x - down.locationInWindow.x,
                                  event.locationInWindow.y - down.locationInWindow.y) >= 5 else { return }
            if pressed != nil && !config.locked {
                lift()
                track(event)
            } else {
                releasePress()
            }
        }

        override func mouseUp(with event: NSEvent) {
            if let activeBadge = pressedBadge {
                let pt = gridPoint(fromWindow: event.locationInWindow)
                let commitRemove = quickRemoveBadgeIndex(at: pt, extraTolerance: 4)
                    .map { config.items[$0].id == activeBadge } ?? false
                pressedBadge = nil
                down = nil
                config.badgePress(nil)
                config.badgeHover(nil)
                if commitRemove {
                    config.removeQuickItem(activeBadge)
                }
                return
            }
            if floating != nil {
                if let mainGrid = receivingMainGrid {
                    let mainPoint = mainGrid.convert(event.locationInWindow, from: nil)
                    let inWindow = window?.contentView?.bounds.contains(event.locationInWindow) ?? false
                    let accepted = !mainGrid.config.locked && (mainGrid.visibleRect.contains(mainPoint) || inWindow)
                    if accepted { mainGrid.updateTarget(at: mainPoint) }
                    let drop = mainGrid.target
                    let commit = mainGrid.config.commit
                    mainGrid.clearDrop()
                    receivingMainGrid = nil
                    originPage = nil
                    tracker.enterDropping()
                    finishLocal()
                    config.lifted([])
                    config.jiggle(false)
                    clearDrop()
                    if accepted, let drop {
                        config.finishFolderExit?(true)
                        commit(drop, [])
                    } else {
                        config.finishFolderExit?(false)
                    }
                    tracker.reset()
                    return
                }
                let localViewPoint = convert(event.locationInWindow, from: nil)
                let point = gridPoint(fromWindow: event.locationInWindow)
                let insideSurface: Bool
                if config.quick {
                    insideSurface = visibleRect.insetBy(dx: -12, dy: -12).contains(localViewPoint)
                } else if config.insideFolderID != nil {
                    insideSurface = visibleRect.contains(localViewPoint)
                } else {
                    insideSurface = window?.contentView?.bounds.contains(event.locationInWindow) ?? visibleRect.contains(localViewPoint)
                }
                let accepted = !config.locked && insideSurface
                if accepted { updateTarget(at: point, allowEdgeTurn: false) }
                let destination = receivingFolder ?? self
                let drop = destination.target
                let commit = destination.config.commit
                if !accepted { restorePage() }
                originPage = nil
                tracker.enterDropping()
                finishLocal()
                config.lifted([])
                config.jiggle(false)
                clearDrop()
                if accepted, let drop { commit(drop, []) }
                tracker.reset()
                return
            }
            guard let down else { return }
            let index = tileIndex(event)
            let activate = pressed == index.map { config.items[$0].id }
            let hadClickCount = down.clickCount
            releasePress()
            config.jiggle(false)
            tracker.reset()
            // Ignore duplicate rapid second click so apps don't launch twice.
            if activate && hadClickCount <= 1 {
                config.tap(index, down.modifierFlags)
            }
        }

        private func releasePress() {
            longPress?.cancel()
            longPress = nil
            down = nil
            pressed = nil
            pressedBadge = nil
            config.press(nil)
            config.badgePress(nil)
        }

        private func lift() {
            stopCrossDragEdgeTimer()
            guard let down, let pressed, !config.locked,
                  let index = config.items.firstIndex(where: { $0.id == pressed }) else { return }
            let tile = config.items[index]
            let ids = config.selection.contains(pressed) ? config.selection : [pressed]
            let metric = config.metrics
            let center = metric.iconCenter(index)
            let scrollY = quickScrollOffsetY
            let downLocal = gridPoint(fromWindow: down.locationInWindow)
            // Keep exact grab offset so the icon never jumps to the cursor center.
            grabOffset = CGPoint(x: downLocal.x - center.x, y: downLocal.y - center.y)

            let reduced = config.reduced
            let liftedSide = reduced ? metric.icon : metric.icon * 1.06
            guard let image = config.dragImage(tile, liftedSide) else { return }

            // Keep the pointer frame independent of the animated preview size.
            let ghost = NSView(frame: CGRect(x: center.x - liftedSide * 0.5,
                                             y: center.y - scrollY - liftedSide * 0.5,
                                             width: liftedSide, height: liftedSide))
            let icon = NSImageView(image: image)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.wantsLayer = true
            icon.layer?.shadowOpacity = 0.28
            icon.layer?.shadowRadius = 10
            icon.layer?.shadowOffset = CGSize(width: 0, height: -5)
            icon.frame = ghost.bounds
            ghost.addSubview(icon)
            dragIcon = icon
            guard let surface = window?.contentView else { return }
            ghost.frame = convert(ghost.frame, to: surface)
            surface.addSubview(ghost, positioned: .above, relativeTo: nil)
            originPage = config.pageIndex
            candidateID = UUID()
            floating = ghost
            dragged = ids
            lastPoint = downLocal
            InternalDragBridge.shared.isLocalDragging = true
            installDragScrollMonitor()
            longPress?.cancel()
            config.press(nil)
            config.lifted(ids)
            tracker.lift(ids, insideFolder: config.insideFolderID)

            let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.floating != nil else { timer.invalidate(); return }
                    guard self.window?.isVisible == true else {
                        self.receivingMainGrid?.clearDrop()
                        self.receivingMainGrid = nil
                        self.finishLocal()
                        self.config.lifted([])
                        self.config.jiggle(false)
                        self.clearDrop()
                        return
                    }
                    if let mainGrid = self.receivingMainGrid {
                        let mainPt = self.convert(self.lastPoint, to: mainGrid)
                        mainGrid.lastPoint = mainPt
                        mainGrid.updateTarget(at: mainPt)
                    } else if self.config.quick {
                        if self.bounds.contains(CGPoint(x: self.lastPoint.x, y: self.lastPoint.y - self.quickScrollOffsetY)) {
                            self.updateTarget(at: self.lastPoint)
                        }
                    } else if let surface = self.window?.contentView {
                        let surfacePt = self.convert(self.lastPoint, to: surface)
                        let tolerance: CGFloat = self.config.canCrossWindowDrag ? 2 : 32
                        if surface.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(surfacePt) {
                            self.updateTarget(at: self.lastPoint)
                        }
                    } else if self.bounds.contains(self.lastPoint) {
                        self.updateTarget(at: self.lastPoint)
                    }
                }
            }
            dwellTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func findMainGrid(in view: NSView) -> InputView? {
            if let input = view as? InputView, input.config.insideFolderID == nil { return input }
            for child in view.subviews {
                if let found = findMainGrid(in: child) { return found }
            }
            return nil
        }

        private func beginExternalSession(ids: [UUID], image: NSImage, contentViewFrame: CGRect, event: NSEvent) {
            guard let surface = window?.contentView else { return }
            let localFrame = convert(contentViewFrame, from: surface)
            InternalDragBridge.shared.begin(ids: ids)
            let item = NSDraggingItem(pasteboardWriter: ids.map(\.uuidString).joined(separator: ",") as NSString)
            item.setDraggingFrame(localFrame, contents: image)
            dragged = ids
            tracker.enterCrossWindow(ids)
            inSession = true
            let session = beginDraggingSession(with: [item], event: event, source: self)
            session.draggingFormation = .none
        }

        private func track(_ event: NSEvent) {
            guard let ghost = floating else { return }
            let localViewPoint = convert(event.locationInWindow, from: nil)
            let scrollY = quickScrollOffsetY
            let point = CGPoint(x: localViewPoint.x, y: localViewPoint.y + scrollY)
            lastPoint = point
            let centerX = localViewPoint.x - grabOffset.x
            let centerY = localViewPoint.y - grabOffset.y
            let localFrame = CGRect(x: centerX - ghost.frame.width * 0.5, y: centerY - ghost.frame.height * 0.5,
                                    width: ghost.frame.width, height: ghost.frame.height)
            ghost.frame = convert(localFrame, to: ghost.superview)

            // Already exited a folder into the same window's main grid: keep smooth in-window tracking
            // (and only promote to an NSDraggingSession on immortal mainGrid if leaving the window itself in Organize Mode).
            if let mainGrid = receivingMainGrid {
                if mainGrid.config.canCrossWindowDrag,
                   let surface = window?.contentView,
                   !surface.bounds.contains(event.locationInWindow),
                   let image = dragIcon?.image {
                    let dragIDs = dragged
                    let winFrame = ghost.frame
                    mainGrid.clearDrop()
                    receivingMainGrid = nil
                    finishLocal()
                    clearDrop()
                    config.lifted([])
                    config.jiggle(false)
                    config.finishFolderExit?(true)
                    mainGrid.beginExternalSession(ids: dragIDs, image: image, contentViewFrame: winFrame, event: event)
                    return
                }
                let mainPoint = mainGrid.convert(event.locationInWindow, from: nil)
                mainGrid.lastPoint = mainPoint
                mainGrid.updateTarget(at: mainPoint)
                return
            }

            if let folderID = config.insideFolderID {
                let expandedFolderBounds = bounds.insetBy(dx: -22, dy: -22)
                if !expandedFolderBounds.contains(localViewPoint) {
                    if let surface = window?.contentView,
                       let mainGrid = findMainGrid(in: surface) {
                        tracker.exitFolder(from: folderID)
                        receivingMainGrid = mainGrid
                        mainGrid.dragged = dragged
                        mainGrid.candidateID = candidateID
                        config.exitFolder(folderID, dragged)
                        let mainPoint = mainGrid.convert(event.locationInWindow, from: nil)
                        mainGrid.lastPoint = mainPoint
                        mainGrid.updateTarget(at: mainPoint)
                        return
                    }
                    if config.canCrossWindowDrag, let image = dragIcon?.image {
                        tracker.exitFolder(from: folderID)
                        config.exitFolder(folderID, dragged)
                        InternalDragBridge.shared.begin(ids: dragged)
                        let item = NSDraggingItem(pasteboardWriter: dragged.map(\.uuidString).joined(separator: ",") as NSString)
                        item.setDraggingFrame(localFrame, contents: image)
                        tracker.enterCrossWindow(dragged)
                        finishLocal()
                        clearDrop()
                        config.jiggle(false)
                        inSession = true
                        let session = beginDraggingSession(with: [item], event: event, source: self)
                        session.draggingFormation = .none
                        return
                    }
                }
                updateTarget(at: point)
                return
            }

            let shouldCrossWindow: Bool
            if !config.canCrossWindowDrag {
                shouldCrossWindow = false
            } else if let surface = window?.contentView {
                shouldCrossWindow = !surface.bounds.contains(event.locationInWindow)
            } else {
                shouldCrossWindow = !bounds.contains(localViewPoint)
            }

            if shouldCrossWindow, let image = dragIcon?.image {
                // Cross-window handoff with the exact same clean transparent icon.
                InternalDragBridge.shared.begin(ids: dragged)
                let item = NSDraggingItem(pasteboardWriter: dragged.map(\.uuidString).joined(separator: ",") as NSString)
                item.setDraggingFrame(localFrame, contents: image)
                tracker.enterCrossWindow(dragged)
                finishLocal()
                clearDrop()
                config.jiggle(false)
                inSession = true
                let session = beginDraggingSession(with: [item], event: event, source: self)
                session.draggingFormation = .none
                return
            }
            updateTarget(at: point)
        }

        private func restorePage() {
            if let originPage { config.pageBy(originPage - config.pageIndex) }
            originPage = nil
        }

        private func finishLocal() {
            InternalDragBridge.shared.isLocalDragging = false
            removeDragScrollMonitor()
            dwellTimer?.invalidate()
            dwellTimer = nil
            floating?.removeFromSuperview()
            floating = nil
            dragIcon = nil
            releasePress()
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // SwiftUI onDrop may request copy. The receiver still moves only layout IDs.
            context == .withinApplication ? [.move, .copy] : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                             operation: NSDragOperation) {
            inSession = false
            InternalDragBridge.shared.clear()
            if operation.isEmpty { restorePage() }
            originPage = nil
            tracker.reset()
            config.lifted([])
            config.jiggle(false)
            clearDrop()
        }

        private func loadDragPayload(from sender: NSDraggingInfo) {
            let bridgeIDs = InternalDragBridge.shared.activeIDs
            if !bridgeIDs.isEmpty {
                urls = []
                dragged = bridgeIDs
                return
            }
            let pasteboard = sender.draggingPasteboard
            if pasteboard.types?.contains(.fileURL) == true {
                let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                urls = (objects as? [URL] ?? []).filter { $0.pathExtension.lowercased() == "app" }
                dragged = []
                return
            }
            urls = []
            guard sender.draggingSource != nil else {
                dragged = []
                return
            }
            var parsed: [UUID] = []
            if let text = pasteboard.string(forType: .string) {
                parsed = text.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            }
            if parsed.isEmpty,
               let strings = pasteboard.readObjects(forClasses: [NSString.self], options: nil) as? [String] {
                parsed = strings.flatMap { $0.split(separator: ",").compactMap { UUID(uuidString: String($0)) } }
            }
            dragged = parsed
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !config.locked, !config.quick else { return [] }
            loadDragPayload(from: sender)
            if !dragged.isEmpty || !urls.isEmpty {
                installDragScrollMonitor()
                startCrossDragEdgeTimerIfNeeded()
            }
            return draggingUpdated(sender)
        }

        override func wantsPeriodicDraggingUpdates() -> Bool { true }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !config.locked, !config.quick else { return [] }
            if dragged.isEmpty && urls.isEmpty {
                loadDragPayload(from: sender)
            }
            guard !dragged.isEmpty || !urls.isEmpty else { return [] }
            startCrossDragEdgeTimerIfNeeded()
            let pt = gridPoint(fromWindow: sender.draggingLocation)
            lastPoint = pt
            updateTarget(at: pt)
            let allowed = sender.draggingSourceOperationMask
            return allowed.contains(.move) && urls.isEmpty ? .move : allowed.intersection(.copy)
        }

        private func findFolder(_ id: UUID, in view: NSView) -> InputView? {
            if let input = view as? InputView, input.config.insideFolderID == id { return input }
            for child in view.subviews {
                if let found = findFolder(id, in: child) { return found }
            }
            return nil
        }

        // Mouse events stay with the view that received mouseDown. Forward them
        // into a spring-loaded folder without ending the original drag.
        private func routePreview(_ point: CGPoint) -> Bool {
            guard let previewPoint, let target, target.group, floating != nil,
                  config.items.indices.contains(target.hit.index) else { return false }
            let tile = config.items[target.hit.index]
            let distance = hypot(point.x - previewPoint.x, point.y - previewPoint.y)
            if distance < 6 && receivingFolder == nil { return true }
            if let surface = window?.contentView,
               let child = findFolder(tile.isFolder ? tile.id : target.folderID, in: surface) {
                let local = convert(point, to: child)
                if child.bounds.insetBy(dx: -20, dy: -20).contains(local) {
                    if tile.isFolder {
                        if receivingFolder == nil, let floating {
                            dragIcon?.frame = floating.bounds
                            dragIcon?.alphaValue = 1
                        }
                        receivingFolder = child
                        child.dragged = dragged
                        child.updateTarget(at: local)
                    }
                    return true
                }
            }
            if receivingFolder == nil && distance < config.metrics.icon * 0.55 { return true }
            receivingFolder?.clearDrop()
            receivingFolder = nil
            self.previewPoint = nil
            tracker.reset()
            return false
        }

        private func updateTarget(at point: CGPoint, allowEdgeTurn: Bool = true) {
            if routePreview(point) { return }
            let clampedPoint = CGPoint(
                x: min(max(0, point.x), max(0, bounds.width - 0.5)),
                y: min(max(0, point.y), max(0, bounds.height - 0.5))
            )
            let rawHit = config.metrics.hit(clampedPoint)
            let hit: GridHit
            if config.quick {
                if config.items.isEmpty {
                    hit = .before(0)
                } else if rawHit.index >= config.items.count {
                    hit = .after(config.items.count - 1)
                } else if case .center(let idx) = rawHit {
                    let center = config.metrics.iconCenter(idx)
                    hit = clampedPoint.x < center.x ? .before(idx) : .after(idx)
                } else {
                    hit = rawHit
                }
            } else {
                hit = rawHit
            }
            let now = ProcessInfo.processInfo.systemUptime
            let edgeMargin: CGFloat = config.insideFolderID == nil ? 24 : 18
            let edge = point.x < edgeMargin ? -1 : point.x > bounds.width - edgeMargin ? 1 : 0
            var group = false
            var groupHover = false
            if config.quick {
                if let scroll = quickScrollView(),
                   let doc = scroll.documentView,
                   doc.bounds.height > scroll.contentView.bounds.height + 1 {
                    let viewY = point.y - quickScrollOffsetY
                    let maxOriginY = max(0, doc.bounds.height - scroll.contentView.bounds.height)
                    var nextY = scroll.contentView.bounds.origin.y
                    if viewY < 24 {
                        nextY += doc.isFlipped ? -12 : 12
                    } else if viewY > bounds.height - 24 {
                        nextY += doc.isFlipped ? 12 : -12
                    }
                    let clampedY = min(maxOriginY, max(0, nextY))
                    if abs(clampedY - scroll.contentView.bounds.origin.y) > 0.5 {
                        scroll.contentView.scroll(to: NSPoint(x: 0, y: clampedY))
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                }
            } else if edge != 0 {
                tracker.reset()
                if allowEdgeTurn && dwell.dwell(.edge(edge), canTurnEdge: config.canTurnEdge(edge), now: now) {
                    config.pageBy(edge)
                }
            } else {
                dwell.reset()
                let result = tracker.updateHover(
                    ids: dragged,
                    hit: hit,
                    point: clampedPoint,
                    metrics: config.metrics,
                    items: config.items,
                    canGroup: config.grouping,
                    folders: config.folders,
                    now: now
                )
                group = result.groupReady
                groupHover = result.lockedTargetIndex != nil
            }
            let effectiveHit: GridHit
            if case .folderHover(_, let lockedIdx, _) = tracker.phase {
                effectiveHit = .center(lockedIdx)
            } else if case .folderCreating(let targetID) = tracker.phase,
                      let idx = config.items.firstIndex(where: { $0.id == targetID }) {
                effectiveHit = .center(idx)
            } else if case .folderOpening(let targetID) = tracker.phase,
                      let idx = config.items.firstIndex(where: { $0.id == targetID }) {
                effectiveHit = .center(idx)
            } else {
                effectiveHit = hit
            }
            let next = GridDrop(hit: effectiveHit, group: group, groupHover: groupHover,
                                ids: dragged, folderID: candidateID, externalFileCount: urls.count)
            if target != next {
                target = next
                previewPoint = group ? point : nil
                if let floating, let dragIcon {
                    let side = floating.bounds.width
                    let size = side * (group ? 0.32 : groupHover ? 0.44 : 1)
                    let shift = groupHover ? side * 0.13 : 0
                    let frame = CGRect(x: (side - size) / 2 + shift, y: (side - size) / 2 + shift,
                                       width: size, height: size)
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = config.reduced ? 0 : 0.14
                        dragIcon.animator().frame = frame
                        dragIcon.animator().alphaValue = group ? 0.65 : 1
                    }
                }
                config.preview(next)
            }
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            clearDrop(forceNotifyPreviewReset: true)
        }
        override func draggingEnded(_ sender: NSDraggingInfo) {
            clearDrop(forceNotifyPreviewReset: true)
        }

        private func clearDrop(forceNotifyPreviewReset: Bool = false) {
            stopCrossDragEdgeTimer()
            if floating == nil {
                removeDragScrollMonitor()
            }
            receivingFolder?.clearDrop()
            receivingFolder = nil
            previewPoint = nil
            tracker.reset()
            if target != nil || forceNotifyPreviewReset {
                config.preview(nil)
            }
            target = nil
            dwell.reset()
            dragged = []
            urls = []
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard !config.quick, !draggingUpdated(sender).isEmpty, let target else { return false }
            let committedTarget = target
            let committedURLs = urls
            InternalDragBridge.shared.clear()
            config.commit(committedTarget, committedURLs)
            clearDrop(forceNotifyPreviewReset: true)
            tracker.reset()
            return true
        }

        override func magnify(with event: NSEvent) {
            guard !config.quick, !config.obscured else { super.magnify(with: event); return }
            if event.magnification < -0.14 {
                config.pinchDismiss()
            }
        }

        var isTrackingScrollSwipe: Bool {
            trackingSwipe
        }

        override func scrollWheel(with event: NSEvent) {
            if config.quick {
                if let scroll = quickScrollView() {
                    scroll.scrollWheel(with: event)
                } else {
                    super.scrollWheel(with: event)
                }
                return
            }
            if floating != nil || receivingMainGrid != nil || (!dragged.isEmpty && target != nil) {
                _ = handleDragScrollWheel(event)
                return
            }
            guard !config.obscured else { return }

            // Release velocity already predicts the inertial tail. Only a fresh
            // direct gesture may start another turn.
            guard event.momentumPhase.isEmpty else { return }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if event.hasPreciseScrollingDeltas && !event.phase.isEmpty {
                if event.phase.contains(.began) {
                    swipe = GridSwipe()
                    trackingSwipe = false
                    verticalSwipe = false
                    pendingSwipeDX = 0
                    pendingSwipeDY = 0
                }
                if event.phase.contains(.cancelled) {
                    trackingSwipe = false
                    verticalSwipe = false
                    pendingSwipeDX = 0
                    pendingSwipeDY = 0
                    swipe = GridSwipe()
                    config.pageBy(0)
                    return
                }
                if !trackingSwipe {
                    pendingSwipeDX += dx
                    pendingSwipeDY += dy
                    guard hypot(pendingSwipeDX, pendingSwipeDY) >= 5 else { return }
                    trackingSwipe = true
                    verticalSwipe = abs(pendingSwipeDX) < abs(pendingSwipeDY) * 0.85
                    let initial = verticalSwipe ? pendingSwipeDY : pendingSwipeDX
                    swipe.track(initial, now: event.timestamp)
                    if verticalSwipe {
                        config.offset(0, GridSwipe.rubberBand(swipe.distance, limit: bounds.height))
                    } else {
                        config.offset(swipe.distance, 0)
                    }
                    if event.phase.contains(.ended) {
                        trackingSwipe = false
                        pendingSwipeDX = 0
                        pendingSwipeDY = 0
                        let step = swipe.finish(width: bounds.width, now: event.timestamp)
                        config.pageBy(verticalSwipe ? 0 : step)
                    }
                    return
                }
                let delta = verticalSwipe ? dy : dx
                if delta != 0 {
                    swipe.track(delta, now: event.timestamp)
                    if verticalSwipe {
                        config.offset(0, GridSwipe.rubberBand(swipe.distance, limit: bounds.height))
                    } else {
                        config.offset(swipe.distance, 0)
                    }
                }
                if event.phase.contains(.ended) && trackingSwipe {
                    trackingSwipe = false
                    pendingSwipeDX = 0
                    pendingSwipeDY = 0
                    let step = swipe.finish(width: bounds.width, now: event.timestamp)
                    config.pageBy(verticalSwipe ? 0 : step)
                }
            } else if event.phase.isEmpty {
                let direction = swipe.wheel(abs(dx) > abs(dy) ? dx : dy, now: event.timestamp)
                if direction != 0 { config.pageBy(direction) }
            }
        }
    }
}
