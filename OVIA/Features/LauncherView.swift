import SwiftUI

struct LauncherView: View {
    @ObservedObject var s: Session
    @ObservedObject var index: ApplicationIndex
    @Environment(\.accessibilityReduceTransparency) var opaque
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.colorScheme) var colorScheme
    var host: Controller { s.host! }
    var p: Preferences { s.prefs }

    var body: some View {
        Group {
            if s.mode == .quick {
                expandedPanel
            } else {
                GeometryReader { proxy in
                    let full = s.mode == .full
                    let insets = full ? GridInsets.fullScreen(for: proxy.size) : GridInsets.window(for: proxy.size)
                    let fsBlock = (full && !s.editing)
                        ? FullScreenBlockMetrics.compute(
                            screenSize: proxy.size,
                            safeTop: s.fullScreenSafeTop,
                            layout: shown,
                            showNames: p.names,
                            fontSize: p.font,
                            showDots: p.dots
                        )
                        : nil
                    let headerTop = fsBlock?.searchTop ?? insets.searchTop
                    let headerHeight: CGFloat = full ? 58 : 48
                    let topGap = fsBlock?.searchToGridGap ?? insets.topGap
                    let gridTopOffset = headerTop + headerHeight + topGap
                    VStack(spacing: 0) {
                        // Main Organize surface directly uses the finished Window Mode ("成品页") header & layout;
                        // all Organize action buttons reside inside the Unorganized floating window.
                        launcherHeader(width: proxy.size.width, full: full, topPadding: headerTop)
                        grid(full: full,
                             horizontalInset: fsBlock?.horizontalInset ?? insets.horizontal,
                             fullScreenBlock: fsBlock,
                             viewportHeight: proxy.size.height,
                             gridTopOffset: gridTopOffset)
                            .padding(.top, topGap)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .overlay(alignment: .bottom) {
                        if s.showRefreshHUD {
                            HStack(spacing: 6) {
                                OVIAIcon(.done, size: 13)
                                    .foregroundStyle(Color.accentColor)
                                Text(tr("App list refreshed"))
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .modifier(OrganizerCapsuleChrome())
                            .padding(.bottom, full ? max(28, insets.dotsBottom * 0.5) : 14)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .animation(s.motion ? .easeOut(duration: 0.18) : nil, value: s.showRefreshHUD)
                }
                .background {
                    // Window mode already sits inside GlassWindow's continuous NSGlassEffectView.
                    // Only Full Screen needs its own full-viewport system backdrop.
                    if s.mode == .full {
                        if opaque {
                            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
                        } else {
                            let dark = colorScheme == .dark
                            let scrim = contrast == .increased ? 0.78 : [dark ? 0.14 : 0.08, 0.02, dark ? 0.18 : 0.12, dark ? 0.26 : 0.20, dark ? 0.38 : 0.32, p.opacity][p.material]
                            Backdrop(style: p.material).ignoresSafeArea()
                            Color(nsColor: .windowBackgroundColor)
                                .opacity(scrim)
                                .ignoresSafeArea()
                        }
                    }
                    blankSpace
                }
            }
        }
        .id(s.prefs.language)
        .environment(\.oviaReduceMotion, !s.motion)
        .onChange(of: s.query) { old, new in
            if old.isEmpty { s.pageBeforeSearch = s.page }
            s.page = new.isEmpty ? s.pageBeforeSearch : 0
            s.selection = []
            if !new.isEmpty { s.folder = nil }
        }
    }

    private var shown: Layout {
        var layout = s.layout
        if s.quick && layout.columns == 0 {
            layout.columns = QuickPanelPositioner.columns(for: max(1, layout.appIDs.count))
        }
        if !s.query.isEmpty && !s.quick {
            let placed = Set(layout.appIDs)
            let groups = layout.pages.joined().filter { $0.isFolder && $0.name.localizedCaseInsensitiveContains(s.query) }
            let ids = index.search(s.query, aliases: s.aliases).filter { id in
                !layout.hidden.contains(id) && index.records[id]?.filtered == false && (!p.localSearch || placed.contains(id))
            }
            layout.pages = [groups + ids.map { Tile(id: $0) }]
            layout.pageOrigins = [.manual]
            layout.locked = true
        }
        return layout
    }

    private func grid(full: Bool,
                      horizontalInset: CGFloat = 0,
                      fullScreenBlock: FullScreenBlockMetrics? = nil,
                      viewportHeight: CGFloat = 0,
                      gridTopOffset: CGFloat = 0,
                      quickPadding: CGSize = .zero,
                      quickTargetSize: CGSize? = nil,
                      quickDockSide: DockSide = .bottom) -> some View {
        let layout = shown
        return LauncherGrid(
            layout: layout,
            quick: s.quick,
            isEditing: s.editing,
            fullScreen: full,
            horizontalInset: horizontalInset,
            fullScreenBlock: fullScreenBlock,
            viewportHeight: viewportHeight,
            gridTopOffset: gridTopOffset,
            quickPadding: quickPadding,
            quickTargetSize: quickTargetSize,
            quickDockSide: quickDockSide,
            showNames: s.quick ? false : p.names,
            showDots: p.dots,
            fontSize: p.font,
            page: $s.page,
            folder: $s.folder,
            selection: $s.selection,
            autoRenameFolderID: $s.autoRenameFolderID,
            label: s.title,
            icon: { id, size in
                if let app = index.records[id] {
                    AppIconView(record: app, size: size)
                } else {
                    Image(systemName: "questionmark.app.dashed").font(.system(size: size * 0.7)).foregroundStyle(.secondary)
                }
            },
            dragImage: { tile, side in
                if tile.isFolder {
                    let paths = tile.children.compactMap { index.records[$0]?.path }
                    return IconCache.shared.cleanFolderDragImage(paths: paths, size: side)
                }
                guard let path = index.records[tile.id]?.path else { return nil }
                return IconCache.shared.cleanDragImage(for: path, size: side)
            },
            menu: { tileMenu($0) },
            open: s.open,
            blank: {
                if s.mode == .full { host.escape() }
                else { host.main?.makeFirstResponder(nil) }
            },
            move: s.move,
            rename: rename,
            files: { s.addFiles($0, to: $1) },
            newFolderName: tr("Folder"),
            removeQuick: s.editing ? { id in s.remove([id]) } : nil
        )
        .onPreferenceChange(GridCapacity.self) { value in if value > 0 { s.capacity = value } }
        .overlay {
            if layout.appIDs.isEmpty && !s.quick {
                if !s.query.isEmpty {
                    Text(tr("No matching apps")).foregroundStyle(.secondary).allowsHitTesting(false)
                } else if !index.ready && index.errorMessage == nil {
                    ProgressView().controlSize(.small)
                } else if s.editing {
                    Text(tr("Drag apps here")).foregroundStyle(.secondary).allowsHitTesting(false)
                } else {
                    Button(tr("Organize")) { host.organize(quick: false) }.buttonStyle(.glass)
                }
            }
        }
    }

    func rename(_ id: UUID, _ name: String) {
        s.change { layout in
            layout.renameFolder(id, to: name)
        }
    }

    /// Expanded Mode (Quick Panel): absolutely clean icon-only glass bubble when running,
    /// and a live bottom-docked bubble with a compact floating toolbar capsule inside a stable
    /// transparent canvas when organizing (eliminating mid-drag NSPanel frame oscillation).
    @ViewBuilder
    private var expandedPanel: some View {
        let side = s.geometry.side.dockSide
        let arrowPad = QuickPanelPositioner.arrowHeight
        let pad = CGSize(
            width: 30 + (side == .left || side == .right ? arrowPad * 0.5 : 0),
            height: 28 + (side == .bottom ? arrowPad * 0.5 : 0)
        )
        if !s.editing {
            let shape = QuickPanelShape(edge: side, tip: s.geometry.tip)
            let bubble = grid(full: false, quickPadding: pad, quickDockSide: side)
                .background {
                    if opaque {
                        shape.fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        Color.clear.glassEffect(.regular, in: shape)
                    }
                }
                .contentShape(shape)

            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if p.quickOutside { host.dismiss() }
                    }
                bubble
                    .padding(QuickPanelPositioner.haloInset)
            }
        } else {
            let geo = s.quickEditGeometry
            let bubbleSize = geo.bubbleSize.width > 1 ? geo.bubbleSize : CGSize(width: 180, height: 134)
            let canvasSize = geo.canvasSize.width > 1 ? geo.canvasSize : CGSize(width: max(480, bubbleSize.width), height: bubbleSize.height + Controller.quickEditCapsuleReserve)
            let editTip = geo.bubbleTip > 0 ? geo.bubbleTip : s.geometry.tip
            let editShape = QuickPanelShape(edge: side, tip: editTip)
            let editMotion: Animation? = s.motion ? .spring(duration: 0.16, bounce: 0) : nil
            let editBubble = grid(full: false, quickPadding: pad, quickTargetSize: bubbleSize, quickDockSide: side)
                .frame(width: bubbleSize.width, height: bubbleSize.height)
                .overlay {
                    if s.layout.appIDs.isEmpty {
                        Text(tr("Add Applications"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, side == .bottom ? arrowPad : 0)
                            .allowsHitTesting(false)
                    }
                }
                .background {
                    if opaque {
                        editShape.fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        Color.clear.glassEffect(.regular, in: editShape)
                    }
                }
                .contentShape(editShape)

            ZStack(alignment: .topLeading) {
                GlassEffectContainer(spacing: 0) {
                    OrganizerToolbarCapsule(s: s, includeLibraryActions: false, includeSavePreset: false)
                        .frame(width: bubbleSize.width)
                }
                .offset(x: geo.bubbleOrigin.x, y: max(0, geo.bubbleOrigin.y - 44))
                editBubble
                    .offset(x: geo.bubbleOrigin.x, y: geo.bubbleOrigin.y)
            }
            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
            .padding(QuickPanelPositioner.haloInset)
            .animation(editMotion, value: geo)
        }
    }

    /// Clean, symmetric header: search capsule is locked strictly to the window geometric center.
    private func launcherHeader(width: CGFloat, full: Bool, topPadding: CGFloat) -> some View {
        let searchWidth = full
            ? min(620, max(320, (width * 0.44).rounded()))
            : min(480, max(264, (width * 0.47).rounded()))
        let searchHeight: CGFloat = full ? 58 : 48
        return ZStack {
            blankSpace
            if p.search || s.revealSearch {
                HStack(spacing: full ? 8 : 6) {
                    OVIAIcon(.search, size: full ? 22 : 20)
                        .foregroundStyle(.secondary)
                    SearchBox(s: s, fontSize: full ? 17 : 15)
                        .frame(maxWidth: .infinity)
                    if !s.query.isEmpty {
                        Button { s.query = "" } label: {
                            OVIAIcon(.cancel, size: full ? 15 : 14).accessibilityLabel(tr("Cancel"))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, full ? 18 : 16)
                .frame(width: searchWidth, height: searchHeight)
                .modifier(OrganizerCapsuleChrome())
            }
        }
        .frame(height: searchHeight)
        .padding(.top, topPadding)
    }

    private var blankSpace: some View {
        DragSpace(action: s.folder != nil ? { s.folder = nil } : s.mode == .full ? { host.escape() } : nil)
            .contextMenu {
                if s.editing {
                    Button(tr("Add Applications"), icon: .add) { host.pickCustomApps() }
                    Button(tr("Refresh Apps"), icon: .refresh) { s.refreshApps(showHUD: true) }
                        .disabled(s.isRefreshingApps)
                }
            }
    }
}

struct OrganizerCapsuleChrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    Capsule().fill(Color(nsColor: .controlBackgroundColor))
                }
            }
            .overlay {
                if contrast == .increased {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.28), lineWidth: 1)
                        .allowsHitTesting(false)
                } else if reduceTransparency {
                    Capsule()
                        .strokeBorder(.primary.opacity(0.16), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .glassEffect(reduceTransparency ? .identity : .regular, in: Capsule())
    }
}

private struct ToolbarCapsuleDivider: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: 0.5, style: .continuous)
            .fill(.primary.opacity(contrast == .increased ? 0.34 : 0.22))
            .frame(width: 1, height: 14)
            .accessibilityHidden(true)
    }
}

private struct LibraryActionButtons: View {
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Button { s.host?.pickCustomApps() } label: {
            OVIAIcon(.add)
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(tr("Add Applications"))
        .help(tr("Choose applications from your Mac to add"))
        .accessibilityHint(tr("Choose applications from your Mac to add"))

        Button { s.refreshApps(showHUD: true) } label: {
            Group {
                if s.isRefreshingApps {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    OVIAIcon(.refresh)
                        .foregroundStyle(s.didJustRefreshApps ? Color.accentColor : Color.primary)
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(IconActionStyle(dimWhenDisabled: !s.isRefreshingApps))
        .disabled(s.isRefreshingApps)
        .accessibilityLabel(tr("Refresh Apps"))
        .accessibilityValue(s.didJustRefreshApps ? tr("App list refreshed") : "")
        .accessibilityHint(tr("Rescan installed applications"))
        .help(tr(s.didJustRefreshApps ? "App list refreshed" : "Rescan installed applications"))
        .animation(reduced ? nil : .easeInOut(duration: 0.2), value: s.didJustRefreshApps)
    }
}

struct LibraryActionsToolbarCapsule: View {
    @ObservedObject var s: Session

    var body: some View {
        HStack(spacing: 4) {
            LibraryActionButtons(s: s)
        }
        .buttonStyle(IconActionStyle())
        .padding(.horizontal, 6)
        .frame(height: 34)
        .modifier(OrganizerCapsuleChrome())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct OrganizerToolbarCapsule: View {
    @ObservedObject var s: Session
    var includeLibraryActions: Bool = false
    var includeSavePreset: Bool

    var body: some View {
        HStack(spacing: 4) {
            if includeLibraryActions {
                LibraryActionButtons(s: s)
                ToolbarCapsuleDivider()
            }

            Button { s.putAllBackFromLibrary() } label: {
                OVIAIcon(.putAllBack)
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .disabled(s.layout.locked || !s.hasUnorganizedApps)
            .accessibilityLabel(tr("Put All Back"))
            .help(tr("Put all unorganized apps back"))

            Button { s.returnAllToLibrary() } label: {
                OVIAIcon(.returnAll)
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .disabled(s.layout.locked || s.layout.appIDs.isEmpty)
            .accessibilityLabel(tr("Return All"))
            .help(tr("Return all apps to Unorganized"))

            if includeSavePreset {
                Button {
                    if let name = s.host?.ask(tr("Save as Preset"), value: s.state.displayName(for: s.layout)), !name.isEmpty {
                        s.host?.endEdit(save: true, asNew: name)
                    }
                } label: {
                    OVIAIcon(.savePreset)
                        .foregroundStyle(.primary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(tr("Save as Preset"))
                .help(tr("Save as Preset"))
            }

            ToolbarCapsuleDivider()

            Button { s.host?.cancelEdit() } label: {
                OVIAIcon(.cancel)
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(tr("Cancel"))
            .help(tr("Cancel"))

            Button { s.host?.endEdit(save: true) } label: {
                OVIAIcon(.done)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(tr("Done"))
            .help(tr("Done"))
        }
        .buttonStyle(IconActionStyle())
        .padding(.horizontal, 6)
        .frame(height: 34)
        .modifier(OrganizerCapsuleChrome())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct DragSpace: NSViewRepresentable {
    var action: (() -> Void)? = nil
    class Area: NSView {
        var action: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if let action { action(); return }
            if event.clickCount == 2 { window?.zoom(nil) }
            else if window?.styleMask.contains(.resizable) == true { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { Area() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Area)?.action = action }
}
