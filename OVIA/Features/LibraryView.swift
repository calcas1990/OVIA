import SwiftUI
import UniformTypeIdentifiers

/// Right-hand "Unorganized" window for the dual-window Organize Mode.
/// Strictly mutually exclusive with the left launcher layout (including folder children).
/// Contains ONLY: search capsule,
/// and vertically scrolling app icon grid.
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

    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var selected = Set<UUID>()
    @State private var anchor: UUID?
    @State private var receiving = false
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

        VStack(spacing: 4) {
            // Minimal capsule search field.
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
            .frame(maxWidth: 268)
            .frame(height: 34)
            .glassEffect(.regular, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.leading, 98)
            .padding(.trailing, 24)
            .padding(.top, 24)
            .background(LibraryDragArea())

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
                if receiving {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
                        .padding(12)
                }
            }
            .contentShape(Rectangle())
            .onDrop(of: [.fileURL, .utf8PlainText], isTargeted: $receiving, perform: accept)
            .onChange(of: ids) { _, current in selected.formIntersection(current) }
        }
        .animation(reduced ? nil : .smooth(duration: 0.2), value: items.map(\.id))
    }

    private func entry(_ app: AppRecord, ids: [UUID]) -> some View {
        let isSelected = selected.contains(app.id)
        let payloadIDs = isSelected ? ids.filter(selected.contains) : [app.id]
        let view = VStack(spacing: 5) {
            AppIconView(record: app, size: 56)
            Text(name(app))
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard !layout.locked else { return }
            add(payloadIDs)
            selected.subtract(payloadIDs)
        }
        .onTapGesture { select(app.id, ids: ids) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name(app))

        return Group {
            if !layout.locked {
                view.onDrag {
                    NSItemProvider(object: payloadIDs.map(\.uuidString).joined(separator: ",") as NSString)
                } preview: {
                    // AppKit snapshots this view before AppIconView's async load can complete.
                    Image(nsImage: IconCache.shared.cleanDragImage(for: app.path, size: 60))
                        .frame(width: 60, height: 60)
                }
            } else {
                view
            }
        }
    }

    private func select(_ id: UUID, ids: [UUID]) {
        searchFocused = false
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor, let start = ids.firstIndex(of: anchor), let end = ids.firstIndex(of: id) {
            let range = Set(ids[min(start, end)...max(start, end)])
            selected = flags.contains(.command) ? selected.union(range) : range
        } else {
            anchor = id
            if flags.contains(.command) { selected.formSymmetricDifference([id]) }
            else { selected = [id] }
        }
    }

    private func accept(_ providers: [NSItemProvider]) -> Bool {
        guard !layout.locked else { return false }
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            let pending = DispatchGroup()
            var results = [Int: URL]()
            for (offset, provider) in providers.enumerated() {
                pending.enter()
                _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
                    DispatchQueue.main.async {
                        defer { pending.leave() }
                        if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                            results[offset] = url
                        }
                    }
                }
            }
            pending.notify(queue: .main) {
                let urls = providers.indices.compactMap { results[$0] }
                if !urls.isEmpty { files(urls) }
            }
            return true
        }
        guard let source = providers.first else { return false }
        let allowed = Set(layout.appIDs + layout.pages.joined().filter(\.isFolder).map(\.id))
        _ = source.loadDataRepresentation(for: .utf8PlainText) { data, _ in
            guard let data, let text = String(data: data, encoding: .utf8) else { return }
            let ids = text.split(separator: ",").compactMap { UUID(uuidString: String($0)) }.filter(allowed.contains)
            if !ids.isEmpty { DispatchQueue.main.async { remove(ids) } }
        }
        return true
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
