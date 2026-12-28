import SwiftUI

extension EnvironmentValues {
    @Entry var oviaReduceMotion = false
}

struct GridCapacity: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

struct LauncherGrid<IconContent: View, MenuContent: View>: View {
    let layout: Layout
    let quick: Bool
    let fullScreen: Bool
    var horizontalInset: CGFloat = 0
    let showNames: Bool
    let showDots: Bool
    let fontSize: Double
    @Binding var page: Int
    @Binding var folder: UUID?
    @Binding var selection: [UUID]
    @Binding var autoRenameFolderID: UUID?
    let label: (UUID) -> String
    @ViewBuilder let icon: (UUID, CGFloat) -> IconContent
    let dragImage: (Tile, CGFloat) -> NSImage?
    @ViewBuilder let menu: (Tile) -> MenuContent
    let open: (UUID) -> Void
    let blank: () -> Void
    let move: ([UUID], Placement, UUID) -> Void
    let rename: (UUID, String) -> Void
    let files: ([URL], Placement) -> Void
    let newFolderName: String

    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.oviaReduceMotion) private var appReduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var folderPage = 0
    @State private var anchor: UnitPoint = .center
    @State private var previewFolder: Tile?
    @State private var jiggling = false

    var reduced: Bool { systemReduced || appReduced }
    var motion: Animation? { reduced ? nil : .smooth(duration: 0.24) }

    var body: some View {
        GeometryReader { proxy in
            let active = previewFolder ?? layout.pages.joined().first { $0.id == folder && $0.isFolder }
            ZStack {
                GridDeck(host: self, container: nil, horizontalInset: horizontalInset, page: $page, anchor: $anchor,
                         previewFolder: $previewFolder, jiggling: $jiggling)
                    .opacity(active == nil ? 1 : 0.26)
                    .accessibilityHidden(active != nil)
                if active != nil && previewFolder == nil {
                    DragSpace(action: { folder = nil })
                }
                if let active {
                    let contentW = max(1, proxy.size.width - horizontalInset * 2)
                    let width = min(max(280, contentW * 0.76), 720)
                    let height = min(max(220, proxy.size.height * 0.78), 520)
                    VStack(spacing: 10) {
                        FolderHeading(folder: active,
                                      locked: layout.locked,
                                      autoRenameFolderID: $autoRenameFolderID,
                                      rename: rename)
                            .padding(.horizontal, 22)
                        GridDeck(host: self, container: active, horizontalInset: 22, page: $folderPage, anchor: $anchor,
                                 previewFolder: $previewFolder, jiggling: $jiggling)
                    }
                    .padding(.vertical, 18)
                    .frame(width: width, height: height)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
                        if opaque {
                            shape.fill(Color(nsColor: .windowBackgroundColor))
                        } else {
                            Color.clear.glassEffect(.regular, in: shape)
                        }
                    }
                    .transition(reduced ? .identity : .scale(scale: 0.22, anchor: anchor).combined(with: .opacity))
                    .id(active.id)
                }
            }
            .animation(motion, value: active?.id)
            .onChange(of: active?.id) { _, _ in folderPage = 0 }
            .onChange(of: folder) { _, _ in selection = [] }
            .onChange(of: layout.pages) { _, _ in
                if folder != nil, active == nil {
                    folder = nil
                }
            }
        }
    }
}

private struct FolderHeading: View {
    let folder: Tile
    let locked: Bool
    @Binding var autoRenameFolderID: UUID?
    let rename: (UUID, String) -> Void
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField(tr("Folder name"), text: $text)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onAppear { focused = true }
                    .onSubmit { save() }
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused && editing { save() }
                    }
            } else {
                Button(folder.name) {
                    text = folder.name
                    editing = true
                }
                .buttonStyle(.plain)
                .disabled(locked)
            }
        }
        .font(.title3.weight(.medium))
        .lineLimit(1)
        .frame(height: 30)
        .onAppear {
            if autoRenameFolderID == folder.id && !locked {
                autoRenameFolderID = nil
                text = folder.name
                editing = true
            }
        }
        .onChange(of: autoRenameFolderID) { _, newValue in
            if newValue == folder.id && !locked {
                autoRenameFolderID = nil
                text = folder.name
                editing = true
            }
        }
    }

    private func save() {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = false
        if !locked && !title.isEmpty && title != folder.name { rename(folder.id, title) }
    }
}

private final class SwipeOffsetModel: ObservableObject {
    @Published var dx: CGFloat = 0
    @Published var dy: CGFloat = 0
    @Published var wheelPull: CGFloat = 0
}

private struct PagedGridTrack<PageContent: View>: View {
    @ObservedObject var swipeOffset: SwipeOffsetModel
    let current: Int
    let count: Int
    let pageStride: CGFloat
    let viewportW: CGFloat
    let size: CGSize
    let edgeFade: CGFloat
    let range: ClosedRange<Int>
    @ViewBuilder let pageBuilder: (Int) -> PageContent

    var body: some View {
        let renderedOffset = GridSwipe.displayOffset(swipeOffset.dx, page: current, count: count, width: pageStride)
        ZStack {
            ForEach(Array(range), id: \.self) { index in
                pageBuilder(index)
                    .frame(width: size.width, height: size.height)
                    .offset(x: CGFloat(index - current) * pageStride + renderedOffset + swipeOffset.wheelPull,
                            y: swipeOffset.dy)
                    .accessibilityHidden(index != current)
                    .allowsHitTesting(index == current)
                    .transition(.identity)
            }
        }
        .frame(width: viewportW, height: size.height)
        .mask {
            if edgeFade > 2 {
                let f = edgeFade / max(1, viewportW)
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.18), location: f * 0.30),
                    .init(color: .black.opacity(0.68), location: f * 0.68),
                    .init(color: .black, location: f),
                    .init(color: .black, location: 1 - f),
                    .init(color: .black.opacity(0.68), location: 1 - f * 0.68),
                    .init(color: .black.opacity(0.18), location: 1 - f * 0.30),
                    .init(color: .clear, location: 1)
                ], startPoint: .leading, endPoint: .trailing)
            } else {
                Rectangle()
            }
        }
    }
}

private struct PageDotsBar: View {
    @ObservedObject var swipeOffset: SwipeOffsetModel
    let current: Int
    let total: Int
    let width: CGFloat
    let pageStride: CGFloat
    let turn: (Int, Int) -> Void

    var body: some View {
        let renderedOffset = GridSwipe.displayOffset(swipeOffset.dx, page: current, count: total, width: pageStride)
        let progress = CGFloat(current) - renderedOffset / max(1, pageStride)
        let active = min(total - 1, max(0, Int(progress.rounded())))
        let visible = max(1, min(total, min(15, Int(width / 17) - 4)))
        let start = max(0, min(total - visible, active - visible / 2))
        HStack(spacing: 0) {
            if total > visible {
                Button { turn(active - 1, total) } label: { OVIAIcon(.previous) }
                    .disabled(active == 0).accessibilityLabel(tr("Previous page"))
            }
            if total > 1 {
                ForEach(start..<(start + visible), id: \.self) { index in
                    Button { turn(index, total) } label: {
                        Circle().frame(width: 6, height: 6).opacity(0.28 + 0.64 * max(0, 1 - abs(Double(index) - Double(progress))))
                            .frame(width: 17, height: 20).contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(tr("Page")) \(index + 1) / \(total)")
                    .accessibilityAddTraits(active == index ? .isSelected : [])
                }
            }
            if total > visible {
                Button { turn(active + 1, total) } label: { OVIAIcon(.next) }
                    .disabled(active == total - 1).accessibilityLabel(tr("Next page"))
            }
        }
        .buttonStyle(.plain)
        .font(.caption2)
        .frame(height: 22)
    }
}

private struct GridDeck<IconContent: View, MenuContent: View>: View {
    let host: LauncherGrid<IconContent, MenuContent>
    let container: Tile?
    let horizontalInset: CGFloat
    @Binding var page: Int
    @Binding var anchor: UnitPoint
    @Binding var previewFolder: Tile?
    @Binding var jiggling: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var prior: GridMetrics?
    @State private var drag: GridDrop?
    @State private var hovered: UUID?
    @State private var pressed: UUID?
    @State private var lifted: [UUID] = []
    @StateObject private var swipeOffset = SwipeOffsetModel()

    private var covered: Bool { container == nil && (host.folder != nil || previewFolder != nil) }

    var body: some View {
        GeometryReader { proxy in
            let showDots = host.showDots && !host.quick
            let viewportW = max(1, proxy.size.width)
            let contentW = max(1, viewportW - horizontalInset * 2)
            let insets = host.fullScreen ? GridInsets.fullScreen(for: proxy.size) : GridInsets.window(for: proxy.size)
            let dotsAreaH: CGFloat = showDots ? 24 + insets.dotsBottom : 0
            let gridAvailW = contentW
            let gridAvailH = max(1, proxy.size.height - (!host.quick ? (container == nil ? dotsAreaH : (showDots ? 24 : 0)) : 0))
            let size = CGSize(width: gridAvailW, height: gridAvailH)
            let pages = container.map { [$0.children.map { Tile(id: $0) }] } ?? host.layout.pages
            let layout = effectiveLayout
            let baseCaption: CGFloat = host.showNames && !host.quick ? ceil(host.fontSize * 1.45) + 6 : 0
            let metrics = GridMetrics(
                size: size,
                layout: layout,
                caption: baseCaption,
                previous: prior,
                quickCount: host.quick ? pages.first?.count : nil,
                fullScreen: host.fullScreen
            )
            let slices = GridSlice.split(pages, capacity: metrics.columns * metrics.rows)
            let current = min(max(0, page), slices.count - 1)
            let slice = slices[current]
            let input = surface(metrics, size, slices, current)

            VStack(spacing: 0) {
                if host.quick {
                    let gap = max(0, metrics.width - metrics.icon)
                    let contentH = CGFloat(metrics.rows) * metrics.icon + CGFloat(max(0, metrics.rows - 1)) * gap
                    ScrollViewReader { reader in
                        ScrollView(.vertical) {
                            quickGrid(slice.items, metrics, gap: gap)
                                .frame(width: size.width, height: max(size.height, contentH))
                                .overlay { input }
                        }
                        .scrollBounceBehavior(.always, axes: .vertical)
                        .scrollIndicators(.never)
                        .onChange(of: host.selection) { _, ids in
                            if let id = ids.last { withAnimation(host.motion) { reader.scrollTo(id) } }
                        }
                    }
                } else {
                    let pageStride = min(viewportW, size.width + horizontalInset)
                    let edgeFade = min(horizontalInset, viewportW * 0.18)
                    let range = max(0, current - 1)...min(slices.count - 1, current + 1)
                    PagedGridTrack(
                        swipeOffset: swipeOffset,
                        current: current,
                        count: slices.count,
                        pageStride: pageStride,
                        viewportW: viewportW,
                        size: size,
                        edgeFade: edgeFade,
                        range: range
                    ) { index in
                        pageContent(slices[index].items, metrics, isCurrent: index == current)
                    }
                    .overlay {
                        input.frame(width: size.width, height: size.height)
                    }
                    if showDots {
                        PageDotsBar(
                            swipeOffset: swipeOffset,
                            current: current,
                            total: slices.count,
                            width: size.width,
                            pageStride: pageStride,
                            turn: turn
                        )
                        .padding(.top, container == nil ? max(8, insets.bottomGap * 0.4) : 0)
                        .padding(.bottom, container == nil ? max(12, insets.dotsBottom * 0.7) : 0)
                        .allowsHitTesting(!covered)
                        .frame(maxWidth: .infinity)
                        .background {
                            if container == nil {
                                DragSpace(action: covered ? { host.folder = nil } : host.fullScreen ? host.blank : nil)
                            }
                        }
                    }
                }
            }
            .preference(key: GridCapacity.self, value: container == nil ? metrics.columns * metrics.rows : 0)
            .onChange(of: metrics, initial: true) { _, value in prior = value }
            .onChange(of: current, initial: true) { _, value in
                if page != value { page = value }
            }
            .onChange(of: slices.count) { _, _ in
                if page != current { page = current }
            }
        }
    }

    private var effectiveLayout: Layout {
        var layout = host.layout
        if container != nil {
            layout.columns = 4
            layout.rows = 3
        }
        return layout
    }

    private func pageContent(_ items: [Tile], _ m: GridMetrics, isCurrent: Bool) -> some View {
        let positions = isCurrent ? drag?.positions(in: items) : nil
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(items.enumerated()), id: \.element.id) { i, tile in
                let p = m.iconCenter(positions?[i] ?? i)
                let isGroupTarget = isCurrent && (drag?.groupHover == true || drag?.group == true) && drag?.hit.index == i
                cell(tile, m, isGroupTarget: isGroupTarget, jigglePhase: Double(i % 4) * 0.08)
                    .position(x: p.x, y: p.y + m.caption * 0.5)
                    .transition(host.reduced ? .identity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(host.motion, value: items)
        .animation(host.motion, value: drag)
    }

    private func quickGrid(_ items: [Tile], _ m: GridMetrics, gap: CGFloat) -> some View {
        let positions = drag?.positions(in: items)
        let columns = Array(repeating: GridItem(.fixed(m.icon), spacing: gap), count: m.columns)
        return LazyVGrid(columns: columns, spacing: gap) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, tile in
                let from = m.iconCenter(i)
                let to = m.iconCenter(positions?[i] ?? i)
                cell(tile, m, isGroupTarget: false, jigglePhase: Double(i % 4) * 0.08)
                    .frame(width: m.icon, height: m.icon)
                    .offset(x: to.x - from.x, y: to.y - from.y)
                    .id(tile.id)
            }
        }
        .animation(host.motion, value: items)
        .animation(host.motion, value: drag)
    }

    @ViewBuilder private func cell(_ tile: Tile, _ m: GridMetrics, isGroupTarget: Bool, jigglePhase: Double) -> some View {
        if tile.isGap {
            Color.clear.accessibilityHidden(true)
        } else {
            let title = tile.isFolder ? tile.name : host.label(tile.id)
            let selected = host.selection.contains(tile.id)
            let isLifted = lifted.contains(tile.id)
            let raising: CGFloat = isGroupTarget ? 1.06 : (pressed == tile.id ? 0.94 : hovered == tile.id ? 1.04 : 1)
            VStack(spacing: host.showNames && !host.quick ? 5 : 0) {
                ZStack {
                    if isGroupTarget && !tile.isFolder {
                        RoundedRectangle(cornerRadius: m.icon * 0.24, style: .continuous)
                            .fill(.thinMaterial)
                            .frame(width: m.icon * 1.14, height: m.icon * 1.14)
                    }
                    if tile.isFolder {
                        folderIcon(tile, side: m.icon)
                    } else {
                        host.icon(tile.id, m.icon)
                            .scaleEffect(isGroupTarget ? 0.28 : 1)
                            .offset(x: isGroupTarget ? -m.icon * 0.27 : 0,
                                    y: isGroupTarget ? -m.icon * 0.27 : 0)
                    }
                }
                .frame(width: m.icon, height: m.icon)
                .scaleEffect(host.reduced ? 1 : raising)
                .rotationEffect(
                    jiggling && !host.reduced && !isLifted ? .degrees(jigglePhase.truncatingRemainder(dividingBy: 0.16) == 0 ? 1.4 : -1.4) : .zero
                )
                .animation(
                    jiggling && !host.reduced && !isLifted
                        ? .easeInOut(duration: 0.13).repeatForever(autoreverses: true).delay(jigglePhase * 0.35)
                        : host.motion,
                    value: jiggling
                )
                .animation(host.motion, value: raising)

                if host.showNames && !host.quick {
                    Text(title).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: host.fontSize))
                        .foregroundStyle(.primary)
                        .shadow(color: colorScheme == .dark ? Color.black.opacity(0.45) : .clear, radius: 1.5, x: 0, y: 0.5)
                        .frame(width: max(40, m.width - 8), height: max(14, m.caption - 4))
                }
            }
            .frame(width: host.quick ? m.icon : m.width - 4,
                   height: host.quick ? m.icon : min(m.height, m.icon + m.caption + 8))
            .background {
                if selected && lifted.isEmpty {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.accentColor.opacity(0.18))
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                }
            }
            // Ensure source slot hides immediately while dragging without fading ghost residue.
            .opacity(isLifted ? 0 : 1)
            .animation(nil, value: isLifted)
            .contentShape(Rectangle())
            .contextMenu { host.menu(tile) }
            .help(host.quick ? "" : title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { activate(tile, anchor: .center) }
        }
    }

    private func folderIcon(_ tile: Tile, side: CGFloat) -> some View {
        let unit = side * 0.255
        return ZStack {
            RoundedRectangle(cornerRadius: side * 0.22, style: .continuous).fill(.quaternary)
            ForEach(Array(tile.children.prefix(9).enumerated()), id: \.element) { i, id in
                host.icon(id, unit)
                    .offset(x: CGFloat(i % 3 - 1) * unit, y: CGFloat(i / 3 - 1) * unit)
            }
        }
        .frame(width: side * 0.9, height: side * 0.9)
    }
}

private extension GridDeck {
    func surface(_ m: GridMetrics, _ size: CGSize, _ slices: [GridSlice], _ current: Int) -> GridInput {
        let slice = slices[current]
        let items = slice.items
        let folders = Set(host.layout.pages.joined().filter(\.isFolder).map(\.id))
        func point(_ index: Int) -> UnitPoint {
            let p = m.iconCenter(index)
            return UnitPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height))
        }
        return GridInput(
            metrics: m,
            items: items,
            pageIndex: current,
            reduced: host.reduced,
            caption: { $0.isFolder ? $0.name : host.label($0.id) },
            fontSize: host.fontSize,
            quick: host.quick,
            locked: host.layout.locked,
            obscured: covered,
            grouping: container == nil && !host.quick,
            insideFolderID: container?.id,
            folders: folders,
            selection: host.selection,
            dragImage: host.dragImage,
            tap: { index, flags in
                if covered {
                    host.folder = nil
                } else if let index {
                    let tile = items[index]
                    if flags.contains(.command) {
                        if host.selection.contains(tile.id) { host.selection.removeAll { $0 == tile.id } }
                        else { host.selection.append(tile.id) }
                    } else if flags.contains(.shift), let first = host.selection.first,
                              let start = items.firstIndex(where: { $0.id == first }) {
                        host.selection = items[min(index, start)...max(index, start)].filter { !$0.isGap }.map(\.id)
                    } else {
                        activate(tile, anchor: point(index))
                    }
                } else if !host.selection.isEmpty {
                    host.selection = []
                } else if container == nil {
                    host.blank()
                }
            },
            key: { code in
                keyboard(code, columns: m.columns, slices: slices, current: current)
            },
            pageBy: { step in
                turn(current + step, slices.count)
            },
            offset: { dx, dy in
                guard !host.reduced else { return }
                swipeOffset.dx = dx
                swipeOffset.dy = dy
            },
            press: { pressed = $0 },
            hover: { hovered = $0 },
            jiggle: { jiggling = $0 },
            lifted: { ids in
                lifted = ids
                // Do NOT write lifted single icon into selection — eliminates blue box!
            },
            preview: { drop in
                drag = drop
                guard container == nil else { return }
                if let drop, drop.group, items.indices.contains(drop.hit.index), !drop.ids.isEmpty {
                    let tile = items[drop.hit.index]
                    anchor = point(drop.hit.index)
                    previewFolder = tile.isFolder ? tile :
                        Tile(id: drop.folderID, name: host.newFolderName, children: [tile.id] + drop.ids)
                } else {
                    previewFolder = nil
                    if drop != nil { host.folder = nil }
                }
            },
            exitFolder: { _, _ in
                host.folder = nil
            },
            pinchDismiss: {
                host.blank()
            },
            commit: { drop, urls in
                let destination = drop.placement(in: slice, folder: container?.id, name: host.newFolderName)
                if case .group(let id, _) = destination {
                    anchor = point(drop.hit.index)
                    let existing = folders.contains(id)
                    if !drop.ids.isEmpty {
                        host.folder = existing ? id : drop.folderID
                        if !existing { host.autoRenameFolderID = drop.folderID }
                    }
                }
                if !urls.isEmpty { host.files(urls, destination) }
                else {
                    host.move(drop.ids, destination, drop.folderID)
                    if case .inside(let id, _) = destination { host.folder = id }
                }
                host.selection = []
            }
        )
    }

    func turn(_ index: Int, _ count: Int) {
        let target = min(count - 1, max(0, index))
        let returning = page == target && !host.reduced
        if returning && target != index && swipeOffset.dx == 0 && swipeOffset.dy == 0 {
            // A discrete wheel tick has no tracking phase to displace the page.
            withAnimation(.easeOut(duration: 0.09)) {
                swipeOffset.wheelPull = index < target ? 18 : -18
            } completion: {
                withAnimation(.spring(duration: 0.32, bounce: 0.15)) { swipeOffset.wheelPull = 0 }
            }
        }
        let motion = returning ? Animation.spring(duration: 0.32, bounce: 0.15) : host.motion
        withAnimation(abs(page - target) <= 1 ? motion : nil) {
            if page != target {
                page = target
                if lifted.isEmpty { host.selection = [] }
            }
            swipeOffset.dx = 0
            swipeOffset.dy = 0
        }
    }

    func activate(_ tile: Tile, anchor: UnitPoint) {
        if tile.isFolder {
            self.anchor = anchor
            host.folder = tile.id
        } else if !tile.isGap {
            host.open(tile.id)
        }
    }

    func keyboard(_ code: Int, columns: Int, slices: [GridSlice], current: Int) -> Bool {
        guard [36, 76, 123, 124, 125, 126].contains(code) else { return false }
        let items = slices[current].items
        let focus = items.firstIndex { $0.id == host.selection.last && !$0.isGap }
        if code == 36 || code == 76 {
            if let index = focus ?? items.firstIndex(where: { !$0.isGap }) {
                activate(items[index], anchor: .center)
            }
            return true
        }
        let step = code == 123 || code == 126 ? -1 : 1
        let delta = step * (code >= 125 ? columns : 1)
        var next = focus.map { $0 + delta } ?? 0
        while items.indices.contains(next), items[next].isGap { next += step }
        if items.indices.contains(next) {
            host.selection = [items[next].id]
        } else if slices.indices.contains(current + step) {
            let adjacent = slices[current + step].items.filter { !$0.isGap }
            turn(current + step, slices.count)
            if let tile = step < 0 ? adjacent.last : adjacent.first { host.selection = [tile.id] }
        }
        return true
    }
}
