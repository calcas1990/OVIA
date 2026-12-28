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
            if s.mode == .quick && !s.editing {
                expandedPanel
            } else {
                GeometryReader { proxy in
                    let full = s.mode == .full
                    let insets = full ? GridInsets.fullScreen(for: proxy.size) : GridInsets.window(for: proxy.size)
                    VStack(spacing: 0) {
                        if s.editing {
                            organizerHeader(width: proxy.size.width)
                        } else {
                            launcherHeader(width: proxy.size.width, full: full, height: insets.headerHeight)
                        }
                        grid(full: full, horizontalInset: insets.horizontal)
                            .padding(.top, insets.topGap)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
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

    private func grid(full: Bool, horizontalInset: CGFloat = 0) -> some View {
        let layout = shown
        return LauncherGrid(
            layout: layout,
            quick: s.quick,
            fullScreen: full,
            horizontalInset: horizontalInset,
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
            newFolderName: tr("Folder")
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
                    Button(tr("Organize…")) { host.organize(quick: false) }.buttonStyle(.glass)
                }
            }
        }
    }

    func rename(_ id: UUID, _ name: String) {
        s.change { layout in
            layout.renameFolder(id, to: name)
        }
    }

    /// Expanded Mode (Quick Panel): absolutely clean icon-only glass bubble.
    /// Zero title, zero app names, zero buttons, zero links, zero pagination dots.
    private var expandedPanel: some View {
        let side = s.geometry.side.dockSide
        let shape = QuickPanelShape(edge: side, tip: s.geometry.tip)
        let arrowPad = QuickPanelPositioner.arrowHeight
        return ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if p.quickOutside { host.dismiss() }
                }
            grid(full: false)
                .padding(.horizontal, 30)
                .padding(.vertical, 28)
                .padding(.bottom, side == .bottom ? arrowPad : 0)
                .padding(.leading, side == .left ? arrowPad : 0)
                .padding(.trailing, side == .right ? arrowPad : 0)
                .background {
                    if opaque {
                        shape.fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        Color.clear.glassEffect(.regular, in: shape)
                    }
                }
                .contentShape(shape)
                .padding(QuickPanelPositioner.haloInset)
        }
    }

    /// Clean, symmetric header: search capsule is locked strictly to the window geometric center.
    private func launcherHeader(width: CGFloat, full: Bool, height: CGFloat) -> some View {
        let searchWidth = min(full ? 540 : 480, max(264, (width * 0.47).rounded()))
        return ZStack {
            blankSpace
            if p.search || s.revealSearch {
                HStack(spacing: 6) {
                    OVIAIcon(.search, size: 20)
                        .foregroundStyle(.secondary)
                    SearchBox(s: s)
                        .frame(maxWidth: .infinity)
                    if !s.query.isEmpty {
                        Button { s.query = "" } label: {
                            OVIAIcon(.cancel, size: 14).accessibilityLabel(tr("Cancel"))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .frame(width: searchWidth, height: full ? 52 : 48)
                .glassEffect(.regular, in: Capsule())
            }
        }
        .frame(height: full ? 52 : 48)
        .padding(.top, full ? s.fullScreenSafeTop + height - 52 : 28)
    }

    private var blankSpace: some View {
        DragSpace(action: s.folder != nil ? { s.folder = nil } : s.mode == .full ? { host.escape() } : nil)
    }

    private func organizerHeader(width: CGFloat) -> some View {
        ZStack {
            blankSpace
            HStack {
                Spacer(minLength: 0)
                GlassEffectContainer(spacing: 0) {
                    HStack(spacing: 12) {
                        Button { s.putAllBackFromLibrary() } label: {
                            OVIAIcon(.putAllBack)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .disabled(s.layout.locked || !s.hasUnorganizedApps)
                        .accessibilityLabel(tr("Put All Back"))
                        .help(tr("Put all unorganized apps back"))

                        Button { s.returnAllToLibrary() } label: {
                            OVIAIcon(.returnAll)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .disabled(s.layout.locked || s.layout.appIDs.isEmpty)
                        .accessibilityLabel(tr("Return All"))
                        .help(tr("Return all apps to Unorganized"))

                        if !s.quick {
                            Button {
                                if let name = host.ask(tr("Save as Preset"), value: s.layout.name), !name.isEmpty {
                                    host.endEdit(save: true, asNew: name)
                                }
                            } label: {
                                OVIAIcon(.savePreset)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(tr("Save as Preset"))
                            .help(tr("Save as Preset"))
                        }

                        Button { host.endEdit(save: false) } label: {
                            OVIAIcon(.cancel)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(tr("Cancel"))
                        .help(tr("Cancel"))

                        Button { host.endEdit(save: true) } label: {
                            OVIAIcon(.done)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(tr("Done"))
                        .help(tr("Done"))
                    }
                    .buttonStyle(IconActionStyle())
                    .padding(.horizontal, 8)
                    .frame(height: 34)
                    .glassEffect(.regular, in: Capsule())
                }
            }
            .padding(.trailing, 22)
        }
        .frame(height: 48)
        .padding(.top, 28)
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
