import AppKit
import SwiftUI

extension Notification.Name {
    static let oviaGridKey = Notification.Name("OVIAGridKey")
}

struct GridDrop: Equatable {
    var hit: GridHit
    var group: Bool
    var groupHover: Bool = false
    var ids: [UUID]
    var folderID = UUID()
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
    var locked: Bool
    var obscured: Bool
    var grouping: Bool
    var insideFolderID: UUID?
    var folders: Set<UUID>
    var selection: [UUID]
    var dragImage: (Tile, CGFloat) -> NSImage?
    var tap: (Int?, NSEvent.ModifierFlags) -> Void
    var key: (Int) -> Bool
    var pageBy: (Int) -> Void
    var offset: (CGFloat, CGFloat) -> Void
    var press: (UUID?) -> Void
    var hover: (UUID?) -> Void
    var jiggle: (Bool) -> Void
    var lifted: ([UUID]) -> Void
    var preview: (GridDrop?) -> Void
    var exitFolder: (UUID, [UUID]) -> Void
    var pinchDismiss: () -> Void
    var commit: (GridDrop, [URL]) -> Void

    func makeNSView(context: Context) -> InputView { InputView(self) }
    func updateNSView(_ view: InputView, context: Context) { view.config = self }

    final class InputView: NSView, NSDraggingSource {
        var config: GridInput
        private var down: NSEvent?
        private var pressed: UUID?
        private var longPress: DispatchWorkItem?
        private var keys: Any?
        private var tracking: NSTrackingArea?
        private var swipe = GridSwipe()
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
        private var lastPoint = CGPoint.zero
        private var originPage: Int?
        private var candidateID = UUID()
        private weak var receivingFolder: InputView?
        private var previewPoint: CGPoint?
        private var trackingSwipe = false
        private var verticalSwipe = false
        private var pendingSwipeDX: CGFloat = 0
        private var pendingSwipeDY: CGFloat = 0

        static func resetInteraction(in view: NSView?) {
            guard let view else { return }
            _ = cancel(in: view)
            if let input = view as? InputView {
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
                input.restorePage()
                input.finishLocal()
                input.config.lifted([])
                input.config.jiggle(false)
                input.clearDrop()
                return true
            }
            return view.subviews.contains { cancel(in: $0) }
        }

        init(_ config: GridInput) {
            self.config = config
            super.init(frame: .zero)
            registerForDraggedTypes([.string, .fileURL])
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
            NotificationCenter.default.removeObserver(self, name: .oviaGridKey, object: nil)
            guard let window else {
                longPress?.cancel()
                dwellTimer?.invalidate()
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

        private func tileIndex(_ event: NSEvent) -> Int? {
            let point = convert(event.locationInWindow, from: nil)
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

        override func mouseMoved(with event: NSEvent) {
            config.hover(tileIndex(event).map { config.items[$0].id })
        }

        override func mouseExited(with event: NSEvent) { config.hover(nil) }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            down = event
            guard let index = tileIndex(event) else {
                if !config.quick && !config.obscured && config.insideFolderID == nil,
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
            if floating != nil {
                let point = convert(event.locationInWindow, from: nil)
                let accepted = !config.locked && visibleRect.contains(point)
                if accepted { updateTarget(at: point) }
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
            config.press(nil)
        }

        private func lift() {
            guard let down, let pressed, !config.locked,
                  let index = config.items.firstIndex(where: { $0.id == pressed }) else { return }
            let tile = config.items[index]
            let ids = config.selection.contains(pressed) ? config.selection : [pressed]
            let metric = config.metrics
            let center = metric.iconCenter(index)
            let downLocal = convert(down.locationInWindow, from: nil)
            // Keep exact grab offset so the icon never jumps to the cursor center.
            grabOffset = CGPoint(x: downLocal.x - center.x, y: downLocal.y - center.y)

            let reduced = config.reduced
            let liftedSide = reduced ? metric.icon : metric.icon * 1.06
            guard let image = config.dragImage(tile, liftedSide) else { return }

            // Keep the pointer frame independent of the animated preview size.
            let ghost = NSView(frame: CGRect(x: center.x - liftedSide * 0.5,
                                             y: center.y - liftedSide * 0.5,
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
            longPress?.cancel()
            config.press(nil)
            config.lifted(ids)
            tracker.lift(ids, insideFolder: config.insideFolderID)

            let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self, self.floating != nil else { timer.invalidate(); return }
                    guard self.window?.isVisible == true else {
                        self.finishLocal()
                        self.config.lifted([])
                        self.config.jiggle(false)
                        self.clearDrop()
                        return
                    }
                    if self.bounds.contains(self.lastPoint) { self.updateTarget(at: self.lastPoint) }
                }
            }
            dwellTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func track(_ event: NSEvent) {
            guard let ghost = floating else { return }
            let point = convert(event.locationInWindow, from: nil)
            lastPoint = point
            let centerX = point.x - grabOffset.x
            let centerY = point.y - grabOffset.y
            let localFrame = CGRect(x: centerX - ghost.frame.width * 0.5, y: centerY - ghost.frame.height * 0.5,
                                    width: ghost.frame.width, height: ghost.frame.height)
            ghost.frame = convert(localFrame, to: ghost.superview)

            let outsideMargin: CGFloat = config.insideFolderID != nil ? 22 : 0
            let expandedBounds = bounds.insetBy(dx: -outsideMargin, dy: -outsideMargin)

            if !expandedBounds.contains(point), let image = dragIcon?.image {
                if let folderID = config.insideFolderID {
                    tracker.exitFolder(from: folderID)
                    config.exitFolder(folderID, dragged)
                }
                // Cross-window handoff with the exact same clean transparent icon.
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
            if operation.isEmpty { restorePage() }
            originPage = nil
            tracker.reset()
            config.lifted([])
            config.jiggle(false)
            clearDrop()
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !config.locked else { return [] }
            let pasteboard = sender.draggingPasteboard
            if pasteboard.types?.contains(.fileURL) == true {
                let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                urls = (objects as? [URL] ?? []).filter { $0.pathExtension.lowercased() == "app" }
            } else if sender.draggingSource != nil, let text = pasteboard.string(forType: .string) {
                dragged = text.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            }
            return draggingUpdated(sender)
        }

        override func wantsPeriodicDraggingUpdates() -> Bool { true }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !config.locked, !dragged.isEmpty || !urls.isEmpty else { return [] }
            updateTarget(at: convert(sender.draggingLocation, from: nil))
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

        private func updateTarget(at point: CGPoint) {
            if routePreview(point) { return }
            let hit = config.metrics.hit(point)
            let now = ProcessInfo.processInfo.systemUptime
            let edge = point.x < 24 ? -1 : point.x > bounds.width - 24 ? 1 : 0
            var group = false
            var groupHover = false
            if config.quick {
                if let event = NSApp.currentEvent { _ = autoscroll(with: event) }
            } else if edge != 0 {
                tracker.reset()
                if dwell.dwell(.edge(edge), now: now) {
                    config.pageBy(edge)
                }
            } else {
                dwell.reset()
                let result = tracker.updateHover(
                    ids: dragged,
                    hit: hit,
                    point: point,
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
                                ids: dragged, folderID: candidateID)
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

        override func draggingExited(_ sender: NSDraggingInfo?) { clearDrop() }
        override func draggingEnded(_ sender: NSDraggingInfo) { clearDrop() }

        private func clearDrop() {
            receivingFolder?.clearDrop()
            receivingFolder = nil
            previewPoint = nil
            tracker.reset()
            if target != nil { config.preview(nil) }
            target = nil
            dwell.reset()
            dragged = []
            urls = []
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard !draggingUpdated(sender).isEmpty, let target else { return false }
            config.commit(target, urls)
            clearDrop()
            tracker.reset()
            return true
        }

        override func magnify(with event: NSEvent) {
            guard !config.quick, !config.obscured else { super.magnify(with: event); return }
            if event.magnification < -0.14 {
                config.pinchDismiss()
            }
        }

        override func scrollWheel(with event: NSEvent) {
            if config.quick { super.scrollWheel(with: event); return }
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
