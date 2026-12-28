import AppKit
import SwiftUI

enum ElasticOverScrollMath {
    static func rubberBand(_ delta: CGFloat, maxOffset: CGFloat = 18) -> CGFloat {
        guard delta != 0, maxOffset > 0 else { return 0 }
        let sign: CGFloat = delta < 0 ? -1 : 1
        let magnitude = abs(delta)
        return sign * maxOffset * (1 - (1 / (magnitude / (maxOffset * 2.2) + 1)))
    }
}

struct ElasticOverScrollModifier: ViewModifier {
    let enabled: Bool
    let resetToken: Int
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @State private var rawOverscroll: CGFloat = 0
    @State private var offsetY: CGFloat = 0
    @State private var settleWork: DispatchWorkItem?

    private var active: Bool { enabled && !systemReduced }

    func body(content: Content) -> some View {
        content
            .offset(y: offsetY)
            .background(ScrollOverScrollBridge(
                active: active,
                onDelta: { delta in
                    settleWork?.cancel()
                    let nextRaw = rawOverscroll + delta
                    // Clamp internal accumulation so release snaps cleanly without long hang.
                    rawOverscroll = max(-160, min(160, nextRaw))
                    offsetY = ElasticOverScrollMath.rubberBand(rawOverscroll, maxOffset: 18)
                    let work = DispatchWorkItem { snapBack() }
                    settleWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
                },
                onEnd: {
                    snapBack()
                },
                onReset: {
                    if rawOverscroll != 0 || offsetY != 0 { snapBack() }
                }
            ))
            .onChange(of: resetToken) { _, _ in
                settleWork?.cancel()
                rawOverscroll = 0
                offsetY = 0
            }
            .onDisappear {
                settleWork?.cancel()
                settleWork = nil
                rawOverscroll = 0
                offsetY = 0
            }
    }

    private func snapBack() {
        settleWork?.cancel()
        settleWork = nil
        rawOverscroll = 0
        guard offsetY != 0 else { return }
        if active {
            withAnimation(.spring(duration: 0.34, bounce: 0.16)) {
                offsetY = 0
            }
        } else {
            offsetY = 0
        }
    }
}

struct ScrollOverScrollBridge: NSViewRepresentable {
    var active: Bool
    var onDelta: (CGFloat) -> Void
    var onEnd: () -> Void
    var onReset: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.active = active
        view.onDelta = onDelta
        view.onEnd = onEnd
        view.onReset = onReset
    }

    final class MonitorView: NSView {
        var active = true
        var onDelta: ((CGFloat) -> Void)?
        var onEnd: (() -> Void)?
        var onReset: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        private func handle(_ event: NSEvent) {
            guard active, let window, event.window === window else { return }
            let localPoint = convert(event.locationInWindow, from: nil)
            guard bounds.contains(localPoint) else { return }

            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                onEnd?()
                return
            }

            let dy = event.scrollingDeltaY
            guard abs(dy) > abs(event.scrollingDeltaX), dy != 0 else { return }
            guard let scrollView = findScrollView(in: superview ?? self, at: event.locationInWindow) else { return }
            guard let doc = scrollView.documentView else { return }

            let clip = scrollView.contentView.bounds
            let docH = doc.bounds.height
            let shortPage = docH <= clip.height + 1
            let atTop: Bool
            let atBottom: Bool
            if shortPage {
                atTop = true
                atBottom = true
            } else if doc.isFlipped {
                atTop = clip.minY <= 1
                atBottom = clip.maxY >= docH - 1
            } else {
                atTop = clip.maxY >= docH - 1
                atBottom = clip.minY <= 1
            }

            let pullingPastTop = atTop && dy > 0
            let pullingPastBottom = atBottom && dy < 0
            let isDiscreteWheel = !event.hasPreciseScrollingDeltas && event.phase.isEmpty
            let isShortTrackpad = shortPage && event.momentumPhase.isEmpty && !event.phase.isEmpty

            if (pullingPastTop || pullingPastBottom) && (isDiscreteWheel || isShortTrackpad) {
                let scaled = isDiscreteWheel ? dy * 11 : dy
                onDelta?(scaled)
            } else if !shortPage && !atTop && !atBottom {
                onReset?()
            }
        }

        private func findScrollView(in root: NSView, at windowPoint: NSPoint) -> NSScrollView? {
            for child in root.subviews.reversed() {
                let point = child.convert(windowPoint, from: nil)
                if child.bounds.contains(point), let hit = findScrollView(in: child, at: windowPoint) {
                    return hit
                }
            }
            if let sv = root as? NSScrollView {
                let point = sv.convert(windowPoint, from: nil)
                return sv.bounds.contains(point) ? sv : nil
            }
            return nil
        }
    }
}
