import Foundation

enum PageOrigin: String, Codable, Equatable {
    case manual
    case automatic
}

struct Tile: Codable, Equatable, Identifiable {
    var id: UUID
    var name = ""
    var children: [UUID] = []
    var isGap = false
    var isFolder: Bool { !children.isEmpty }
}

struct Layout: Codable, Equatable, Identifiable {
    static let defaultColumns = 6
    static let defaultRows = 4

    var id = UUID()
    var name = ""
    var symbol = "square.grid.2x2"
    var pages: [[Tile]] = [[]]
    var pageOrigins: [PageOrigin] = [.manual]
    var hidden: Set<UUID> = []
    var icon: Double = 72
    var density = 1
    var scale = 0
    var columns = Layout.defaultColumns
    var rows = Layout.defaultRows
    var locked = false
    var defaultPage = 0

    static func panel(id: UUID = UUID(), icon: Double = 64) -> Layout {
        Layout(id: id, icon: icon, columns: 0, rows: 0)
    }

    init(id: UUID = UUID(),
         name: String = "",
         symbol: String = "square.grid.2x2",
         pages: [[Tile]] = [[]],
         pageOrigins: [PageOrigin]? = nil,
         hidden: Set<UUID> = [],
         icon: Double = 72,
         density: Int = 1,
         scale: Int = 0,
         columns: Int = Layout.defaultColumns,
         rows: Int = Layout.defaultRows,
         locked: Bool = false,
         defaultPage: Int = 0) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.pages = pages.isEmpty ? [[]] : pages
        if let pageOrigins, pageOrigins.count == self.pages.count {
            self.pageOrigins = pageOrigins
        } else {
            self.pageOrigins = Array(repeating: .manual, count: self.pages.count)
        }
        self.hidden = hidden
        self.icon = icon
        self.density = density
        self.scale = scale
        self.columns = columns
        self.rows = rows
        self.locked = locked
        self.defaultPage = defaultPage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "square.grid.2x2"
        let decodedPages = try c.decodeIfPresent([[Tile]].self, forKey: .pages) ?? [[]]
        pages = decodedPages.isEmpty ? [[]] : decodedPages
        let decodedOrigins = try c.decodeIfPresent([PageOrigin].self, forKey: .pageOrigins)
        if let decodedOrigins, decodedOrigins.count == pages.count {
            pageOrigins = decodedOrigins
        } else {
            pageOrigins = Array(repeating: .manual, count: pages.count)
        }
        hidden = try c.decodeIfPresent(Set<UUID>.self, forKey: .hidden) ?? []
        icon = try c.decodeIfPresent(Double.self, forKey: .icon) ?? 72
        density = try c.decodeIfPresent(Int.self, forKey: .density) ?? 1
        scale = try c.decodeIfPresent(Int.self, forKey: .scale) ?? 0
        columns = try c.decodeIfPresent(Int.self, forKey: .columns) ?? Layout.defaultColumns
        rows = try c.decodeIfPresent(Int.self, forKey: .rows) ?? Layout.defaultRows
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        defaultPage = try c.decodeIfPresent(Int.self, forKey: .defaultPage) ?? 0
    }

    var appIDs: [UUID] {
        pages.joined().filter { !$0.isGap }.flatMap { $0.isFolder ? $0.children : [$0.id] }
    }

    var resolvedColumns: Int { columns > 0 ? columns : Self.defaultColumns }
    var resolvedRows: Int { rows > 0 ? rows : Self.defaultRows }

    /// Captures layout structure while ignoring real-time visual tweaks (e.g., icon size slider).
    struct StructuralSignature: Equatable {
        let id: UUID
        let name: String
        let pages: [[Tile]]
        let pageOrigins: [PageOrigin]
        let hidden: Set<UUID>
        let columns: Int
        let rows: Int
        let locked: Bool
        let defaultPage: Int
    }

    var structuralSignature: StructuralSignature {
        StructuralSignature(
            id: id,
            name: name,
            pages: pages,
            pageOrigins: pageOrigins,
            hidden: hidden,
            columns: columns,
            rows: rows,
            locked: locked,
            defaultPage: defaultPage
        )
    }
}

enum Placement {
    case before(UUID), after(UUID), group(UUID, String), inside(UUID, Int), slot(Int, Int), end(Int)
}

extension Layout {
    func valid() -> Bool {
        guard !pages.isEmpty, pageOrigins.count == pages.count,
              (40...192).contains(icon), (0...2).contains(density),
              (0...2).contains(scale), (0...32).contains(columns), (0...32).contains(rows),
              (0...100_000).contains(defaultPage) else { return false }

        var seen = hidden
        for tile in pages.joined() {
            guard seen.insert(tile.id).inserted, tile.children.count != 1,
                  !(tile.isFolder && tile.isGap) else { return false }
            for child in tile.children where !seen.insert(child).inserted { return false }
        }
        return true
    }

    mutating func appendPage(origin: PageOrigin = .manual) {
        pages.append([])
        pageOrigins.append(origin)
    }

    mutating func swapPages(_ i: Int, _ j: Int) {
        guard pages.indices.contains(i), pages.indices.contains(j), i != j else { return }
        pages.swapAt(i, j)
        ensureOriginsAligned()
        pageOrigins.swapAt(i, j)
        pageOrigins[i] = .manual
        pageOrigins[j] = .manual
    }

    mutating func removePage(at index: Int) {
        guard pages.count > 1, pages.indices.contains(index) else { return }
        pages.remove(at: index)
        ensureOriginsAligned()
        pageOrigins.remove(at: index)
    }

    mutating func renameFolder(_ id: UUID, to newName: String) {
        for p in pages.indices {
            if let j = pages[p].firstIndex(where: { $0.id == id }) {
                pages[p][j].name = newName
                ensureOriginsAligned()
                pageOrigins[p] = .manual
                return
            }
        }
    }

    mutating func ensureOriginsAligned() {
        if pageOrigins.count != pages.count {
            let existing = pageOrigins
            pageOrigins = pages.indices.map { existing.indices.contains($0) ? existing[$0] : .manual }
        }
    }

    mutating func remove(_ ids: [UUID], preserveEmptyPages: Bool = false) {
        guard !locked, !ids.isEmpty else { return }
        ensureOriginsAligned()
        let selected = Set(ids)
        let result = pages.map { page in page.compactMap { $0.removing(selected) } }
        commit(result, origins: pageOrigins, preserveEmptyPages: preserveEmptyPages)
    }

    /// All hit tests and insertion indices refer to the original pages. A failed
    /// drop never mutates the source, even if it would dissolve a folder.
    mutating func move(_ ids: [UUID],
                       to placement: Placement,
                       allowGaps: Bool = true,
                       markManual: Bool = true,
                       folderID: UUID = UUID(),
                       preserveEmptyPages: Bool = false) {
        guard !locked, !ids.isEmpty else { return }
        ensureOriginsAligned()
        var selected = Set<UUID>()
        let ordered = ids.filter { selected.insert($0).inserted }
        var existing: [UUID: Tile] = [:]
        for tile in pages.joined() where selected.contains(tile.id) {
            guard !tile.isGap, selected.isDisjoint(with: tile.children) else { return }
            existing[tile.id] = tile
        }
        let payload = ordered.map { existing[$0] ?? Tile(id: $0) }
        var result = pages
        var nextOrigins = pageOrigins
        var consumed = selected
        switch placement {
        case .slot(let page, let offset):
            guard (0...pages.count).contains(page), (0...100_000).contains(offset) else { return }
            if page == pages.count { result.append([]); nextOrigins.append(.manual) }
            if offset < result[page].count, result[page][offset].isGap {
                for tile in result[page].dropFirst(offset).prefix(payload.count) {
                    guard tile.isGap else { break }
                    consumed.insert(tile.id)
                }
            }
            let original = result[page]
            let prefix = original.prefix(offset).compactMap { $0.removing(selected) }
            let emptySlot = offset >= original.count || original[offset].isGap
            let gaps = allowGaps && emptySlot ? offset - prefix.count : 0
            result[page] = prefix + (0..<gaps).map { _ in Tile(id: UUID(), isGap: true) }
                + payload + original.dropFirst(offset).compactMap { $0.removing(consumed) }
            if markManual { nextOrigins[page] = .manual }
            for p in pages.indices where p != page {
                result[p] = pages[p].compactMap { $0.removing(selected) }
            }
        case .end(let page):
            guard (0...pages.count).contains(page) else { return }
            result = pages.map { $0.compactMap { $0.removing(selected) } }
            if page == pages.count { result.append([]); nextOrigins.append(.manual) }
            result[page].append(contentsOf: payload)
            if markManual { nextOrigins[page] = .manual }
        case .before(let target), .after(let target), .inside(let target, _), .group(let target, _):
            guard !selected.contains(target) else { return }
            var found = false
            for p in pages.indices {
                var next: [Tile] = []
                for tile in pages[p] {
                    if tile.id == target {
                        found = true
                        if markManual { nextOrigins[p] = .manual }
                        switch placement {
                        case .before:
                            next += payload
                            if let remaining = tile.removing(selected) { next.append(remaining) }
                        case .after:
                            if let remaining = tile.removing(selected) { next.append(remaining) }
                            next += payload
                        case .group(_, let name):
                            guard !tile.isGap, !payload.contains(where: \.isFolder) else { return }
                            if tile.isFolder {
                                var updated = tile
                                updated.children = tile.children.filter { !selected.contains($0) } + ordered
                                next.append(updated)
                            } else {
                                next.append(Tile(id: folderID, name: name, children: [target] + ordered))
                            }
                        case .inside(_, let index):
                            guard tile.isFolder, !payload.contains(where: \.isFolder),
                                  (0...tile.children.count).contains(index) else { return }
                            var updated = tile
                            updated.children = tile.children.prefix(index).filter { !selected.contains($0) }
                                + ordered + tile.children.dropFirst(index).filter { !selected.contains($0) }
                            next.append(updated)
                        default: return
                        }
                    } else if let child = tile.children.firstIndex(of: target) {
                        switch placement {
                        case .before: move(ordered, to: .inside(tile.id, child), markManual: markManual, preserveEmptyPages: preserveEmptyPages)
                        case .after: move(ordered, to: .inside(tile.id, child + 1), markManual: markManual, preserveEmptyPages: preserveEmptyPages)
                        default: break
                        }
                        return
                    } else if let remaining = tile.removing(selected) {
                        next.append(remaining)
                    }
                }
                result[p] = next
            }
            guard found else { return }
        }
        hidden.subtract(selected)
        commit(result, origins: nextOrigins, preserveEmptyPages: preserveEmptyPages)
    }

    private mutating func commit(_ result: [[Tile]], origins: [PageOrigin], preserveEmptyPages: Bool = false) {
        var kept: [[Tile]] = []
        var keptOrigins: [PageOrigin] = []
        for (index, page) in result.enumerated() {
            if !preserveEmptyPages {
                let hadItems = pages.indices.contains(index) && pages[index].contains { !$0.isGap }
                if hadItems && page.allSatisfy(\.isGap) { continue }
            }
            kept.append(page)
            keptOrigins.append(origins.indices.contains(index) ? origins[index] : .manual)
        }
        if preserveEmptyPages {
            // Keep emptied intermediate pages in-place during Organize Mode, while collapsing
            // trailing blank pages in `pages` so `LauncherGrid` always exposes exactly 1 trailing blank page.
            while kept.count > 1, kept.last?.allSatisfy(\.isGap) == true {
                kept.removeLast()
                keptOrigins.removeLast()
            }
        }
        if kept.isEmpty {
            pages = [[]]
            pageOrigins = [.manual]
        } else {
            pages = kept
            pageOrigins = keptOrigins
        }
    }
}

private extension Tile {
    func removing(_ ids: Set<UUID>) -> Tile? {
        guard !ids.contains(id) else { return nil }
        guard isFolder else { return self }
        var result = self
        result.children.removeAll(where: ids.contains)
        switch result.children.count {
        case 0: return nil
        case 1: return Tile(id: result.children[0])
        default: return result
        }
    }
}
