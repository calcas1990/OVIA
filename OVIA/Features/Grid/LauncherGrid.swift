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
    var isEditing: Bool = false
    let fullScreen: Bool
    var horizontalInset: CGFloat = 0
    var fullScreenBlock: FullScreenBlockMetrics? = nil
    var viewportHeight: CGFloat = 0
    var gridTopOffset: CGFloat = 0
    var quickPadding: CGSize = .zero
    var quickTargetSize: CGSize? = nil
    var quickDockSide: DockSide = .bottom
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
    var removeQuick: ((UUID) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.oviaReduceMotion) private var appReduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var folderPage = 0
    @State private var anchor: UnitPoint = .center
    @State private var previewFolder: Tile?
    @State private var draggingOutOfFolder = false
    @State private var jiggling = false

    var reduced: Bool { systemReduced || appReduced }
    var motion: Animation? { reduced ? nil : .smooth(duration: 0.24) }

    var body: some View {
        GeometryReader { proxy in
            let active = previewFolder ?? layout.pages.joined().first { $0.id == folder && $0.isFolder }
            let cardMetrics = Self.folderCardGeometry(
                gridAreaSize: proxy.size,
                horizontalInset: horizontalInset,
                fullScreen: fullScreen,
                viewportHeight: viewportHeight,
                gridTopOffset: gridTopOffset
            )
            ZStack {
                GridDeck(host: self, container: nil, horizontalInset: horizontalInset, cardGeometry: cardMetrics,
                         page: $page, anchor: $anchor, previewFolder: $previewFolder,
                         draggingOutOfFolder: $draggingOutOfFolder, jiggling: $jiggling)
                    .opacity(active == nil || draggingOutOfFolder ? 1 : 0.26)
                    .accessibilityHidden(active != nil && !draggingOutOfFolder)
                if active != nil && previewFolder == nil && !draggingOutOfFolder {
                    DragSpace(action: { folder = nil })
                }
                if let active {
                    VStack(spacing: 10) {
                        FolderHeading(folder: active,
                                      locked: layout.locked,
                                      autoRenameFolderID: $autoRenameFolderID,
                                      rename: rename)
                            .padding(.horizontal, 22)
                        GridDeck(host: self, container: active, horizontalInset: 22, cardGeometry: cardMetrics,
                                 page: $folderPage, anchor: $anchor, previewFolder: $previewFolder,
                                 draggingOutOfFolder: $draggingOutOfFolder, jiggling: $jiggling)
                    }
                    .padding(.vertical, 18)
                    .frame(width: cardMetrics.width, height: cardMetrics.height)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
                        if opaque {
                            shape.fill(Color(nsColor: .windowBackgroundColor))
                        } else {
                            Color.clear.glassEffect(.regular, in: shape)
                        }
                    }
                    // When dragging an app out of the folder, collapse the folder visually while keeping
                    // its InputView mounted until drop/cancel so AppKit never aborts the in-window drag.
                    .opacity(draggingOutOfFolder ? 0 : 1)
                    .scaleEffect(draggingOutOfFolder ? 0.22 : 1, anchor: anchor)
                    .allowsHitTesting(!draggingOutOfFolder)
                    .transition(reduced ? .identity : .scale(scale: 0.22, anchor: anchor).combined(with: .opacity))
                    .offset(y: cardMetrics.verticalShift)
                    .id(active.id)
                }
            }
            .animation(motion, value: active?.id)
            .animation(motion, value: draggingOutOfFolder)
            .onChange(of: active?.id) { _, _ in folderPage = 0 }
            .onChange(of: folder) { _, newValue in
                selection = []
                if newValue == nil { draggingOutOfFolder = false }
            }
            .onChange(of: layout.pages) { _, _ in
                if folder != nil, active == nil {
                    draggingOutOfFolder = false
                    folder = nil
                }
            }
        }
    }

    struct FolderCardGeometry: Equatable {
        let gridAreaSize: CGSize
        let width: CGFloat
        let height: CGFloat
        let localCenterY: CGFloat
        let verticalShift: CGFloat
    }

    static func folderCardGeometry(gridAreaSize: CGSize,
                                   horizontalInset: CGFloat,
                                   fullScreen: Bool,
                                   viewportHeight: CGFloat,
                                   gridTopOffset: CGFloat) -> FolderCardGeometry {
        let contentW = max(1, gridAreaSize.width - horizontalInset * 2)
        let width = min(max(280, contentW * 0.76), 720)
        let referenceH = viewportHeight > 0 ? viewportHeight : gridAreaSize.height
        let idealLocalCenterY = viewportHeight > 0
            ? (viewportHeight * 0.5 - gridTopOffset)
            : (gridAreaSize.height * 0.5)
        let maxSymmetricH = max(220, min(gridAreaSize.height - 16, (idealLocalCenterY + 2) * 2))
        let maxCardH = min(520, maxSymmetricH)
        let height = min(max(220, (referenceH * (fullScreen ? 0.56 : 0.68)).rounded()), maxCardH)
        let minSafeCenterY = height * 0.5 - 2
        let maxSafeCenterY = max(minSafeCenterY, gridAreaSize.height - height * 0.5 - 12)
        let localCenterY = min(max(idealLocalCenterY, minSafeCenterY), maxSafeCenterY)
        let verticalShift = (localCenterY - gridAreaSize.height * 0.5).rounded()
        return FolderCardGeometry(gridAreaSize: gridAreaSize,
                                  width: width,
                                  height: height,
                                  localCenterY: localCenterY,
                                  verticalShift: verticalShift)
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
                    .accessibilityLabel(String(format: tr("Page %d of %d"), index + 1, total))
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
    let cardGeometry: LauncherGrid<IconContent, MenuContent>.FolderCardGeometry
    @Binding var page: Int
    @Binding var anchor: UnitPoint
    @Binding var previewFolder: Tile?
    @Binding var draggingOutOfFolder: Bool
    @Binding var jiggling: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var prior: GridMetrics?
    @State private var drag: GridDrop?
    @State private var hovered: UUID?
    @State private var pressed: UUID?
    @State private var hoveredBadge: UUID?
    @State private var pressedBadge: UUID?
    @State private var lifted: [UUID] = []
    @State private var dragTrailingBlankPage = false
    @StateObject private var swipeOffset = SwipeOffsetModel()

    private var covered: Bool { container == nil && !draggingOutOfFolder && (host.folder != nil || previewFolder != nil) }

    var body: some View {
        GeometryReader { proxy in
            let fsBlock = container == nil ? host.fullScreenBlock : nil
            let showDots = host.showDots && !host.quick
            let viewportW = max(1, proxy.size.width)
            let contentW = fsBlock?.contentWidth ?? max(1, viewportW - horizontalInset * 2)
            let insets = host.fullScreen ? GridInsets.fullScreen(for: proxy.size) : GridInsets.window(for: proxy.size)
            let dotsTopPad: CGFloat = container == nil ? max(6, insets.bottomGap * 0.28) : 0
            let dotsBotPad: CGFloat = container == nil ? insets.dotsBottom : 0
            let dotsAreaH: CGFloat = showDots ? (container == nil ? dotsTopPad + 22 + dotsBotPad : 24) : 0
            let gridAvailW = contentW
            let gridAvailH = fsBlock?.gridHeight ?? max(1, proxy.size.height - (!host.quick ? dotsAreaH : 0))
            let size: CGSize = {
                if host.quick, let target = host.quickTargetSize, target.width > 1, target.height > 1 {
                    return target
                }
                return CGSize(width: gridAvailW, height: gridAvailH)
            }()
            let pages = container.map { [$0.children.map { Tile(id: $0) }] } ?? host.layout.pages
            let layout = effectiveLayout
            let baseCaption: CGFloat = host.showNames && !host.quick ? ceil(host.fontSize * 1.45) + 6 : 0
            let quickCount = host.quick ? max(1, pages.first?.count ?? 0) : nil
            let metrics = fsBlock?.gridMetrics ?? GridMetrics(
                size: size,
                layout: layout,
                caption: baseCaption,
                previous: prior,
                quickCount: quickCount,
                quickPadding: host.quick ? host.quickPadding : .zero,
                fullScreen: host.fullScreen
            )
            let baseSlices = GridSlice.split(pages, capacity: metrics.columns * metrics.rows)
            let lastBaseHasItems = baseSlices.last?.items.contains(where: { !$0.isGap }) ?? false
            // In unlocked Main-Canvas Organize Mode (`host.isEditing`), ALWAYS expose 1 trailing blank page
            // whenever the last page has at least 1 item so users can scroll onto it with mouse wheel/trackpad;
            // outside Organize Mode, spawn a trailing blank page on demand during edge-hold dragging.
            let hasOrganizeTrailingBlank = host.isEditing && container == nil && !host.quick && !host.layout.locked && lastBaseHasItems
            let showTrailingBlank = hasOrganizeTrailingBlank
                || (dragTrailingBlankPage && container == nil && !host.quick && !host.layout.locked && lastBaseHasItems)
            let slices = showTrailingBlank
                ? baseSlices + [GridSlice(logicalPage: pages.count, start: 0, items: [])]
                : baseSlices
            let current = min(max(0, page), slices.count - 1)
            let slice = slices[current]
            let input = surface(metrics, size, slices, baseSlicesCount: baseSlices.count, hasOrganizeTrailingBlank: hasOrganizeTrailingBlank, current: current)

            VStack(spacing: 0) {
                if host.quick {
                    let gap = max(0, metrics.width - metrics.icon)
                    let contentH = CGFloat(metrics.rows) * metrics.icon + CGFloat(max(0, metrics.rows - 1)) * gap + host.quickPadding.height * 2
                    let needsScroll = contentH > size.height + 0.5
                    if needsScroll {
                        // Overflow: keep GridInput.InputView OUTSIDE SwiftUI ScrollView while clipping
                        // the scroll viewport strictly inside the glass body above/aside the pointer arrow
                        // so scrolled icons never bleed outside the glass contour onto the Dock.
                        let arrowPad = QuickPanelPositioner.arrowHeight
                        let topClip: CGFloat = 6
                        let bottomClip: CGFloat = host.quickDockSide == .bottom ? arrowPad + 6 : 6
                        let leadClip: CGFloat = host.quickDockSide == .left ? arrowPad + 4 : 4
                        let trailClip: CGFloat = host.quickDockSide == .right ? arrowPad + 4 : 4
                        let clipW = max(40, size.width - leadClip - trailClip)
                        let clipH = max(40, size.height - topClip - bottomClip)
                        ZStack(alignment: .topLeading) {
                            ScrollViewReader { reader in
                                ScrollView(.vertical) {
                                    quickScrollableGrid(slice.items, metrics, gap: gap)
                                        .padding(.top, max(8, host.quickPadding.height - topClip))
                                        .padding(.bottom, max(12, host.quickPadding.height))
                                        .frame(width: size.width,
                                               height: max(clipH, contentH - topClip),
                                               alignment: .top)
                                        .offset(x: -leadClip)
                                }
                                .scrollBounceBehavior(.always, axes: .vertical)
                                .scrollIndicators(.never)
                                .frame(width: clipW, height: clipH)
                                .clipShape(RoundedRectangle(cornerRadius: max(12, QuickPanelPositioner.cornerRadius - 5), style: .continuous))
                                .offset(x: leadClip, y: topClip)
                                .onChange(of: host.selection) { _, ids in
                                    if let id = ids.last { withAnimation(host.motion) { reader.scrollTo(id) } }
                                }
                            }
                            input
                                .frame(width: size.width, height: size.height)
                                .transaction { $0.animation = nil }
                        }
                        .frame(width: size.width, height: size.height)
                    } else {
                        // Direct coordinate positioning (ZERO NSScrollView / NSClipView) so live 1→5 column
                        // and 1→2 row expansions never clip the rightmost icon during NSEventTrackingRunLoopMode.
                        ZStack(alignment: .topLeading) {
                            quickDirectGrid(slice.items, metrics)
                                .frame(width: size.width, height: size.height)
                            input
                                .frame(width: size.width, height: size.height)
                                .transaction { $0.animation = nil }
                        }
                        .frame(width: size.width, height: size.height)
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
                        .padding(.top, fsBlock?.dotsTopGap ?? (container == nil ? max(6, insets.bottomGap * 0.28) : 0))
                        .padding(.bottom, fsBlock != nil ? 0 : (container == nil ? insets.dotsBottom : 0))
                        .allowsHitTesting(!covered)
                        .frame(maxWidth: .infinity)
                        .background {
                            if container == nil {
                                DragSpace(action: covered ? { host.folder = nil } : host.fullScreen ? host.blank : nil)
                            }
                        }
                    }
                    if fsBlock != nil {
                        Spacer(minLength: 0)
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
            .onChange(of: lifted) { _, newLifted in
                if newLifted.isEmpty && drag == nil && dragTrailingBlankPage {
                    dragTrailingBlankPage = false
                }
            }
            .onChange(of: drag) { _, newDrag in
                if lifted.isEmpty && newDrag == nil && dragTrailingBlankPage {
                    dragTrailingBlankPage = false
                }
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

    private func quickDirectGrid(_ items: [Tile], _ m: GridMetrics) -> some View {
        let positions = drag?.positions(in: items)
        let quickMotion: Animation? = host.reduced ? nil : .spring(duration: 0.16, bounce: 0)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(items.enumerated()), id: \.element.id) { i, tile in
                let p = m.iconCenter(positions?[i] ?? i)
                cell(tile, m, isGroupTarget: false, jigglePhase: Double(i % 4) * 0.08)
                    .frame(width: m.icon, height: m.icon)
                    .position(x: p.x, y: p.y)
                    .id(tile.id)
            }
        }
        .animation(quickMotion, value: items)
        .animation(quickMotion, value: drag)
        .animation(quickMotion, value: m)
    }

    private func quickScrollableGrid(_ items: [Tile], _ m: GridMetrics, gap: CGFloat) -> some View {
        let positions = drag?.positions(in: items)
        let columns = Array(repeating: GridItem(.fixed(m.icon), spacing: gap), count: m.columns)
        let quickMotion: Animation? = host.reduced ? nil : .spring(duration: 0.16, bounce: 0)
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
        .animation(quickMotion, value: items)
        .animation(quickMotion, value: drag)
    }

    @ViewBuilder private func cell(_ tile: Tile, _ m: GridMetrics, isGroupTarget: Bool, jigglePhase: Double) -> some View {
        if tile.isGap {
            Color.clear.accessibilityHidden(true)
        } else {
            let title = tile.isFolder ? tile.name : host.label(tile.id)
            let selected = host.selection.contains(tile.id)
            let isLifted = lifted.contains(tile.id)
            let showQuickRemoveBadge = host.isEditing && !host.layout.locked && !isLifted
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
                .overlay {
                    if showQuickRemoveBadge {
                        QuickOrganizeBadge(
                            kind: .remove,
                            isPressed: pressedBadge == tile.id,
                            isHovered: hoveredBadge == tile.id
                        )
                        .offset(x: m.icon * 0.5 - QuickOrganizeBadge.cornerCenterInset,
                                y: -m.icon * 0.5 + QuickOrganizeBadge.cornerCenterInset)
                        .allowsHitTesting(false)
                    }
                }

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
    func surface(_ m: GridMetrics,
                 _ size: CGSize,
                 _ slices: [GridSlice],
                 baseSlicesCount: Int,
                 hasOrganizeTrailingBlank: Bool,
                 current: Int) -> GridInput {
        let slice = slices[current]
        let items = slice.items
        let folders = Set(host.layout.pages.joined().filter(\.isFolder).map(\.id))
        func point(_ index: Int) -> UnitPoint {
            let p = m.iconCenter(index)
            guard container == nil, cardGeometry.width > 1, cardGeometry.height > 1 else {
                return UnitPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height))
            }
            let iconLocalX = (cardGeometry.gridAreaSize.width - size.width) * 0.5 + p.x
            let cardMinX = (cardGeometry.gridAreaSize.width - cardGeometry.width) * 0.5
            let cardMinY = cardGeometry.localCenterY - cardGeometry.height * 0.5
            let ax = (iconLocalX - cardMinX) / cardGeometry.width
            let ay = (p.y - cardMinY) / cardGeometry.height
            return UnitPoint(x: min(max(ax, -0.4), 1.4), y: min(max(ay, -0.4), 1.4))
        }
        return GridInput(
            metrics: m,
            items: items,
            pageIndex: current,
            reduced: host.reduced,
            caption: { $0.isFolder ? $0.name : host.label($0.id) },
            fontSize: host.fontSize,
            quick: host.quick,
            canCrossWindowDrag: !host.quick && host.isEditing,
            showQuickRemoveBadges: host.isEditing && !host.layout.locked,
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
            canTurnEdge: { step in
                guard !host.quick else { return false }
                if step < 0 {
                    return current > 0
                }
                if step > 0 {
                    if current < slices.count - 1 { return true }
                    if current == baseSlicesCount - 1,
                       !hasOrganizeTrailingBlank,
                       !dragTrailingBlankPage,
                       container == nil,
                       !host.layout.locked {
                        let moving = Set(lifted)
                        let lastItems = slices.last?.items ?? []
                        return lastItems.contains { !$0.isGap && !moving.contains($0.id) }
                    }
                }
                return false
            },
            pageBy: { step in
                let targetIdx = current + step
                if step > 0,
                   current == baseSlicesCount - 1,
                   !hasOrganizeTrailingBlank,
                   !dragTrailingBlankPage,
                   container == nil,
                   !host.quick,
                   !host.layout.locked,
                   (!lifted.isEmpty || drag != nil) {
                    let moving = Set(lifted)
                    let lastItems = slices.last?.items ?? []
                    let hasRemainingItems = lastItems.contains { !$0.isGap && !moving.contains($0.id) }
                    if hasRemainingItems {
                        dragTrailingBlankPage = true
                        turn(baseSlicesCount, baseSlicesCount + 1)
                        return
                    }
                }
                if dragTrailingBlankPage && !hasOrganizeTrailingBlank && targetIdx < baseSlicesCount {
                    turn(targetIdx, slices.count)
                    dragTrailingBlankPage = false
                    return
                }
                turn(targetIdx, slices.count)
            },
            offset: { dx, dy in
                guard !host.reduced else { return }
                swipeOffset.dx = dx
                swipeOffset.dy = dy
            },
            press: { pressed = $0 },
            hover: { hovered = $0 },
            badgePress: { pressedBadge = $0 },
            badgeHover: { hoveredBadge = $0 },
            removeQuickItem: { id in host.removeQuick?(id) },
            jiggle: { jiggling = $0 },
            lifted: { ids in
                lifted = ids
                // Do NOT write lifted single icon into selection — eliminates blue box!
            },
            preview: { drop in
                drag = drop
                guard container == nil else { return }
                if !draggingOutOfFolder, let drop, drop.group, items.indices.contains(drop.hit.index), !drop.ids.isEmpty {
                    let tile = items[drop.hit.index]
                    anchor = point(drop.hit.index)
                    previewFolder = tile.isFolder ? tile :
                        Tile(id: drop.folderID, name: host.newFolderName, children: [tile.id] + drop.ids)
                } else {
                    previewFolder = nil
                    if drop != nil && !draggingOutOfFolder { host.folder = nil }
                }
            },
            exitFolder: { _, _ in
                draggingOutOfFolder = true
            },
            finishFolderExit: { closeFolder in
                draggingOutOfFolder = false
                if closeFolder { host.folder = nil }
            },
            pinchDismiss: {
                host.blank()
            },
            commit: { drop, urls in
                dragTrailingBlankPage = false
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
