import AppKit
import SwiftUI

/// Right-hand "Unorganized" window for the dual-window Organize Mode.
/// Strictly mutually exclusive with the left launcher layout (including folder children).
/// Uses pure synchronous AppKit `NSDraggingSession` + `NSDraggingDestination` so cross-window
/// drags into borderless `LauncherPanel` or `GlassWindow` never deadlock on `NSItemProvider`.
struct LibraryView: View {
    @ObservedObject var index: ApplicationIndex
    @Binding var query: String
    let layout: Layout
    let aliases: [UUID: String]
    let add: ([UUID]) -> Void
    let remove: ([UUID]) -> Void
    let files: ([URL]) -> Void
    let unhide: ([UUID]) -> Void
    let motion: Bool
    var quickOrganize: Bool = false
    var organizerSession: Session? = nil

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected = Set<UUID>()
    @State private var anchor: UUID?
    @State private var receiving = false
    @State private var hoveredAddBadgeID: UUID?
    @State private var pressedAddBadgeID: UUID?
    @FocusState private var searchFocused: Bool

    private func name(_ app: AppRecord) -> String { aliases[app.id] ?? app.name }

    private func pendingApps(placed: Set<UUID>) -> [AppRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasQuery = !trimmed.isEmpty
        let hits = hasQuery ? Set(index.search(trimmed, aliases: aliases, includeOffline: false)) : []
        return index.records.values.filter { item in
            guard item.available, !item.filtered, !layout.hidden.contains(item.id) else { return false }
            // Mutually exclusive: any app already on the main grid OR inside a folder is excluded here.
            guard !placed.contains(item.id) else { return false }
            guard !hasQuery || hits.contains(item.id) else { return false }
            return true
        }.sorted {
            let comparison = name($0).localizedStandardCompare(name($1))
            return comparison == .orderedSame ? $0.path < $1.path : comparison == .orderedAscending
        }
    }

    var body: some View {
        let placed = Set(layout.appIDs)
        let items = pendingApps(placed: placed)
        let ids = items.map(\.id)
        let removableIDs = placed.union(layout.pages.joined().filter(\.isFolder).map(\.id))

        VStack(spacing: 4) {
            // Top header bar aligned cleanly on the 30pt traffic-light centerline:
            // holds both the Search capsule and (in Main-Canvas Organize) the 5-button toolbar capsule.
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    OVIAIcon(.search, size: 16).foregroundStyle(.secondary)
                    TextField(tr("Search"), text: $query)
                        .font(.system(size: 13))
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                    if !query.isEmpty {
                        Button { query = "" } label: { OVIAIcon(.cancel, size: 14).accessibilityLabel(tr("Cancel")) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .frame(minWidth: 120, maxWidth: quickOrganize ? 268 : .infinity)
                .frame(height: 34)
                .glassEffect(.regular, in: Capsule())

                if !quickOrganize, let toolbarSession = organizerSession {
                    OrganizerToolbarCapsule(s: toolbarSession, includeSavePreset: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: quickOrganize ? .center : .leading)
            .padding(.leading, 88)
            .padding(.trailing, 18)
            .padding(.top, 13)
            .padding(.bottom, 2)
            .background(LibraryDragArea())

            if let toolbarSession = organizerSession {
                HStack(spacing: 8) {
                    Button {
                        toolbarSession.host?.pickCustomApps()
                    } label: {
                        HStack(spacing: 5) {
                            OVIAIcon(.add, size: 13)
                            Text(tr("Add Applications"))
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: Capsule())

                    Button {
                        toolbarSession.refreshApps()
                    } label: {
                        HStack(spacing: 5) {
                            OVIAIcon(toolbarSession.didJustRefreshApps ? .done : .refresh, size: 13)
                                .foregroundStyle(toolbarSession.didJustRefreshApps ? Color.accentColor : Color.primary)
                            Text(toolbarSession.didJustRefreshApps ? tr("App list refreshed") : tr("Refresh Apps"))
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: Capsule())

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 2)
            }

            // Pure icon grid of unorganized apps only.
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84, maximum: 100), spacing: 10)], spacing: 14) {
                    ForEach(items) { app in
                        entry(app, ids: ids)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 26)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.always, axes: .vertical)
            .modifier(ElasticOverScrollModifier(enabled: motion, resetToken: 0))
            .clipped()
            .mask {
                GeometryReader { proxy in
                    let fadeH = min(24, proxy.size.height * 0.16)
                    let f = fadeH / max(1, proxy.size.height)
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.18), location: f * 0.30),
                        .init(color: .black.opacity(0.68), location: f * 0.68),
                        .init(color: .black, location: f),
                        .init(color: .black, location: 1 - f),
                        .init(color: .black.opacity(0.68), location: 1 - f * 0.68),
                        .init(color: .black.opacity(0.18), location: 1 - f * 0.30),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
            .overlay {
                if items.isEmpty {
                    if !index.ready, index.errorMessage == nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(query.isEmpty ? tr("No unorganized apps") : tr("No matching apps"))
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                if !quickOrganize && receiving {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if !quickOrganize {
                    LibraryDropDestination(
                        locked: layout.locked,
                        allowedRemovableIDs: removableIDs,
                        onTargetedChanged: { targeted in
                            if receiving != targeted {
                                receiving = targeted
                            }
                        },
                        onRemoveIDs: { resolvedIDs in
                            remove(resolvedIDs)
                        },
                        onDropFiles: { urls in
                            files(urls)
                        }
                    )
                }
            }
            .onDisappear {
                receiving = false
            }
            .onChange(of: ids) { _, current in selected.formIntersection(current) }
            .contextMenu {
                if let toolbarSession = organizerSession {
                    Button(tr("Add Applications"), icon: .add) {
                        toolbarSession.host?.pickCustomApps()
                    }
                    Button(tr("Refresh Apps"), icon: .refresh) {
                        toolbarSession.refreshApps()
                    }
                }
            }
        }
        .animation(reduced ? nil : .smooth(duration: 0.2), value: items.map(\.id))
    }

    private func entry(_ app: AppRecord, ids: [UUID]) -> some View {
        let isSelected = selected.contains(app.id)
        let payloadIDs = isSelected ? ids.filter(selected.contains) : [app.id]
        let iconSide: CGFloat = 56
        return VStack(spacing: 5) {
            ZStack {
                AppIconView(record: app, size: iconSide)
                if !layout.locked {
                    if quickOrganize {
                        QuickAddBadgeButton(label: "\(tr("Add")) \(name(app))") {
                            add([app.id])
                            selected.remove(app.id)
                        }
                        .offset(x: iconSide * 0.5 - QuickOrganizeBadge.cornerCenterInset,
                                y: -iconSide * 0.5 + QuickOrganizeBadge.cornerCenterInset)
                    } else {
                        QuickOrganizeBadge(
                            kind: .add,
                            isPressed: pressedAddBadgeID == app.id,
                            isHovered: hoveredAddBadgeID == app.id
                        )
                        .offset(x: iconSide * 0.5 - QuickOrganizeBadge.cornerCenterInset,
                                y: -iconSide * 0.5 + QuickOrganizeBadge.cornerCenterInset)
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(width: iconSide, height: iconSide)

            Text(name(app))
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background {
            if !quickOrganize && isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
            }
        }
        .overlay {
            if !quickOrganize {
                LibraryTileDragSource(
                    appPath: app.path,
                    payloadIDs: payloadIDs,
                    iconSide: iconSide,
                    locked: layout.locked,
                    onSelect: { flags in
                        select(app.id, ids: ids, flags: flags)
                    },
                    onDoubleClick: {
                        guard !layout.locked else { return }
                        add(payloadIDs)
                        selected.subtract(payloadIDs)
                    },
                    onAddBadgeClick: {
                        guard !layout.locked else { return }
                        add([app.id])
                        selected.remove(app.id)
                    },
                    onAddBadgeVisualState: { isHovered, isPressed in
                        if isHovered {
                            if hoveredAddBadgeID != app.id { hoveredAddBadgeID = app.id }
                        } else if hoveredAddBadgeID == app.id {
                            hoveredAddBadgeID = nil
                        }
                        if isPressed {
                            if pressedAddBadgeID != app.id { pressedAddBadgeID = app.id }
                        } else if pressedAddBadgeID == app.id {
                            pressedAddBadgeID = nil
                        }
                    },
                    onDragEnded: { committed in
                        if committed {
                            selected.subtract(payloadIDs)
                        }
                    }
                )
            }
        }
        .accessibilityElement(children: quickOrganize ? .contain : .ignore)
        .accessibilityLabel(name(app))
        .contextMenu {
            if !layout.locked {
                Button(tr("Add"), icon: .add) {
                    add(payloadIDs)
                    selected.subtract(payloadIDs)
                }
            }
            Button(tr("Show in Finder"), icon: .show) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
            }
            if let toolbarSession = organizerSession {
                if toolbarSession.isCustomApp(app) {
                    Divider()
                    Button(tr("Remove from Custom Apps"), icon: .delete) {
                        toolbarSession.removeCustomApp(id: app.id)
                        selected.remove(app.id)
                    }
                }
                Divider()
                Button(tr("Add Applications"), icon: .add) {
                    toolbarSession.host?.pickCustomApps()
                }
                Button(tr("Refresh Apps"), icon: .refresh) {
                    toolbarSession.refreshApps()
                }
            }
        }
    }

    private func select(_ id: UUID, ids: [UUID], flags: NSEvent.ModifierFlags) {
        searchFocused = false
        if flags.contains(.shift), let anchor, let start = ids.firstIndex(of: anchor), let end = ids.firstIndex(of: id) {
            let range = Set(ids[min(start, end)...max(start, end)])
            selected = flags.contains(.command) ? selected.union(range) : range
        } else {
            anchor = id
            if flags.contains(.command) { selected.formSymmetricDifference([id]) }
            else { selected = [id] }
        }
    }
}

/// Pure AppKit drag source for each unorganized app tile.
/// Writes a synchronous `NSPasteboardItem` string payload and populates `InternalDragBridge`,
/// avoiding `NSItemProvider` lazy pasteboard promises that can deadlock cross-window AppKit drops.
struct LibraryTileDragSource: NSViewRepresentable {
    var appPath: String
    var payloadIDs: [UUID]
    var iconSide: CGFloat = 56
    var locked: Bool
    var onSelect: (NSEvent.ModifierFlags) -> Void
    var onDoubleClick: () -> Void
    var onAddBadgeClick: () -> Void = {}
    var onAddBadgeVisualState: (_ hovered: Bool, _ pressed: Bool) -> Void = { _, _ in }
    var onDragEnded: (Bool) -> Void

    func makeNSView(context: Context) -> SourceView {
        SourceView(config: self)
    }

    func updateNSView(_ nsView: SourceView, context: Context) {
        nsView.config = self
    }

    final class SourceView: NSView, NSDraggingSource {
        var config: LibraryTileDragSource
        private var downEvent: NSEvent?
        private var startedDrag = false
        private var pressingAddBadge = false
        private var trackingArea: NSTrackingArea?

        init(config: LibraryTileDragSource) {
            self.config = config
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: .zero,
                                      options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
                                      owner: self,
                                      userInfo: nil)
            addTrackingArea(area)
            trackingArea = area
        }

        func addBadgeCenter() -> CGPoint {
            let inset = QuickOrganizeBadge.cornerCenterInset
            return CGPoint(x: bounds.midX + config.iconSide * 0.5 - inset,
                           y: 4 + inset)
        }

        func isPointInAddBadge(_ localPoint: CGPoint, extraTolerance: CGFloat = 0) -> Bool {
            guard !config.locked else { return false }
            let c = addBadgeCenter()
            let half = QuickOrganizeBadge.hitTargetSize * 0.5 + extraTolerance
            return abs(localPoint.x - c.x) <= half && abs(localPoint.y - c.y) <= half
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                return nil
            }
            let local = convert(point, from: superview)
            return bounds.contains(local) ? self : nil
        }

        override func scrollWheel(with event: NSEvent) {
            nextResponder?.scrollWheel(with: event)
        }

        override func mouseMoved(with event: NSEvent) {
            let local = convert(event.locationInWindow, from: nil)
            config.onAddBadgeVisualState(isPointInAddBadge(local), false)
        }

        override func mouseExited(with event: NSEvent) {
            if !pressingAddBadge {
                config.onAddBadgeVisualState(false, false)
            }
        }

        override func mouseDown(with event: NSEvent) {
            downEvent = event
            startedDrag = false
            let local = convert(event.locationInWindow, from: nil)
            if isPointInAddBadge(local) {
                pressingAddBadge = true
                config.onAddBadgeVisualState(true, true)
            } else {
                pressingAddBadge = false
                config.onAddBadgeVisualState(false, false)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard !startedDrag, !config.locked, !config.payloadIDs.isEmpty, let down = downEvent else { return }
            let dx = event.locationInWindow.x - down.locationInWindow.x
            let dy = event.locationInWindow.y - down.locationInWindow.y
            let threshold: CGFloat = pressingAddBadge ? 6 : 4
            if hypot(dx, dy) >= threshold {
                // Pulling past threshold seamlessly starts native cross-window drag even from the corner!
                if pressingAddBadge {
                    pressingAddBadge = false
                    config.onAddBadgeVisualState(false, false)
                }
                startNativeDrag(from: down, currentEvent: event)
            } else if pressingAddBadge {
                let local = convert(event.locationInWindow, from: nil)
                let inside = isPointInAddBadge(local, extraTolerance: 4)
                config.onAddBadgeVisualState(inside, inside)
            }
        }

        override func mouseUp(with event: NSEvent) {
            let wasPressingBadge = pressingAddBadge
            pressingAddBadge = false
            config.onAddBadgeVisualState(false, false)
            defer {
                downEvent = nil
                startedDrag = false
            }
            guard !startedDrag, downEvent != nil else { return }
            let local = convert(event.locationInWindow, from: nil)
            if wasPressingBadge {
                if isPointInAddBadge(local, extraTolerance: 4) {
                    config.onAddBadgeClick()
                }
                return
            }
            guard bounds.insetBy(dx: -4, dy: -4).contains(local) else { return }
            if event.clickCount == 2 {
                config.onDoubleClick()
            } else if event.clickCount == 1 {
                config.onSelect(event.modifierFlags)
            }
        }

        @discardableResult
        func startNativeDrag(from initiatingEvent: NSEvent, currentEvent: NSEvent? = nil) -> NSDraggingSession? {
            guard !config.locked, !config.payloadIDs.isEmpty else { return nil }
            startedDrag = true
            let ids = config.payloadIDs
            InternalDragBridge.shared.begin(ids: ids)

            let pbItem = NSPasteboardItem()
            pbItem.setString(ids.map(\.uuidString).joined(separator: ","), forType: .string)

            let iconSide: CGFloat = 58
            let image = IconCache.shared.cleanDragImage(for: config.appPath, size: iconSide)
            let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
            let iconOrigin = CGPoint(x: (bounds.width - iconSide) * 0.5, y: 4)
            dragItem.setDraggingFrame(CGRect(origin: iconOrigin, size: CGSize(width: iconSide, height: iconSide)),
                                      contents: image)

            let session = beginDraggingSession(with: [dragItem], event: initiatingEvent, source: self)
            session.draggingFormation = .none
            session.animatesToStartingPositionsOnCancelOrFail = true
            _ = currentEvent
            return session
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? [.move, .copy] : []
        }

        func draggingSession(_ session: NSDraggingSession,
                             endedAt screenPoint: NSPoint,
                             operation: NSDragOperation) {
            downEvent = nil
            startedDrag = false
            InternalDragBridge.shared.clear()
            config.onDragEnded(!operation.isEmpty)
        }
    }
}

/// Pure AppKit drop receiver covering the Unorganized grid area while remaining transparent
/// to normal clicks and scroll wheel events (`hitTest` returns `nil`).
struct LibraryDropDestination: NSViewRepresentable {
    var locked: Bool
    var allowedRemovableIDs: Set<UUID>
    var onTargetedChanged: (Bool) -> Void
    var onRemoveIDs: ([UUID]) -> Void
    var onDropFiles: ([URL]) -> Void

    func makeNSView(context: Context) -> DropView {
        DropView(config: self)
    }

    func updateNSView(_ nsView: DropView, context: Context) {
        nsView.config = self
    }

    final class DropView: NSView {
        var config: LibraryDropDestination
        private var targeted = false

        private static let acceptedTypes: [NSPasteboard.PasteboardType] = [
            .string,
            .fileURL,
            NSPasteboard.PasteboardType("public.plain-text"),
            NSPasteboard.PasteboardType("public.text")
        ]

        init(config: LibraryDropDestination) {
            self.config = config
            super.init(frame: .zero)
            registerForDraggedTypes(Self.acceptedTypes)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func setTargeted(_ value: Bool) {
            guard targeted != value else { return }
            targeted = value
            config.onTargetedChanged(value)
        }

        private func extractPayload(from sender: NSDraggingInfo) -> (ids: [UUID], urls: [URL]) {
            let bridgeIDs = InternalDragBridge.shared.activeIDs
            if !bridgeIDs.isEmpty {
                return (bridgeIDs.filter(config.allowedRemovableIDs.contains), [])
            }
            let pb = sender.draggingPasteboard
            if pb.types?.contains(.fileURL) == true {
                let objects = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                let urls = (objects as? [URL] ?? []).filter { $0.isFileURL }
                if !urls.isEmpty { return ([], urls) }
            }
            guard sender.draggingSource != nil else { return ([], []) }
            if let text = pb.string(forType: .string) {
                let ids = text.split(separator: ",")
                    .compactMap { UUID(uuidString: String($0)) }
                    .filter(config.allowedRemovableIDs.contains)
                return (ids, [])
            }
            return ([], [])
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            draggingUpdated(sender)
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            guard !config.locked else {
                setTargeted(false)
                return []
            }
            let payload = extractPayload(from: sender)
            guard !payload.ids.isEmpty || !payload.urls.isEmpty else {
                setTargeted(false)
                return []
            }
            setTargeted(true)
            let allowed = sender.draggingSourceOperationMask
            if !payload.urls.isEmpty {
                return allowed.intersection(.copy)
            }
            return allowed.contains(.move) ? .move : allowed.intersection(.copy)
        }

        override func draggingExited(_ sender: NSDraggingInfo?) {
            setTargeted(false)
        }

        override func draggingEnded(_ sender: NSDraggingInfo) {
            setTargeted(false)
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            guard !config.locked else {
                setTargeted(false)
                return false
            }
            let payload = extractPayload(from: sender)
            setTargeted(false)
            guard !payload.ids.isEmpty || !payload.urls.isEmpty else { return false }
            InternalDragBridge.shared.clear()
            if !payload.urls.isEmpty {
                config.onDropFiles(payload.urls)
            } else {
                config.onRemoveIDs(payload.ids)
            }
            return true
        }
    }
}

private struct QuickAddBadgeButton: View {
    let label: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Color.clear
                .frame(width: QuickOrganizeBadge.hitTargetSize, height: QuickOrganizeBadge.hitTargetSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(Style(hovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
    }

    private struct Style: ButtonStyle {
        let hovered: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .overlay {
                    QuickOrganizeBadge(kind: .add, isPressed: configuration.isPressed, isHovered: hovered)
                        .allowsHitTesting(false)
                }
        }
    }
}

private struct LibraryDragArea: NSViewRepresentable {
    class Area: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.zoom(nil) }
            else if window?.styleMask.contains(.resizable) == true { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { Area() }
    func updateNSView(_ view: NSView, context: Context) {}
}
