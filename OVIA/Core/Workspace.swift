import Foundation

struct Preferences: Codable, Equatable {
    static let primaryShortcutKey = "launch"

    /// Single source of truth for the active, mutually exclusive launch mode.
    var launchMode: Mode = .window
    var dock = true, status = true, resident = true, showAtLogin = false
    var trackpadPinchGesture = false
    var rememberMode = false, rememberPreset = true, rememberPage = true
    var afterLaunch = true, outside = true, pinned = false, floating = false
    var quickLaunch = true, quickOutside = true, quickNames = false, quickTitle = false, quickLink = false
    var follow = false, names = true, dots = true, search = true, animate = true, reduce = false
    var gaps = true, autoAdd = false, localSearch = false, backup = true
    var dockMode = Mode.window, menuMode = Mode.window, initial = Mode.window, last = Mode.window
    var language = 0, appearance = 0, material = 0
    var font = 13.0, opacity = 0.25
    var roots: [URL] = []
    var customApps: [URL] = []
    var shortcuts: [String: Shortcut] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dock = try c.decodeIfPresent(Bool.self, forKey: .dock) ?? true
        status = try c.decodeIfPresent(Bool.self, forKey: .status) ?? true
        resident = try c.decodeIfPresent(Bool.self, forKey: .resident) ?? true
        showAtLogin = try c.decodeIfPresent(Bool.self, forKey: .showAtLogin) ?? false
        trackpadPinchGesture = try c.decodeIfPresent(Bool.self, forKey: .trackpadPinchGesture) ?? false
        rememberMode = try c.decodeIfPresent(Bool.self, forKey: .rememberMode) ?? false
        rememberPreset = try c.decodeIfPresent(Bool.self, forKey: .rememberPreset) ?? true
        rememberPage = try c.decodeIfPresent(Bool.self, forKey: .rememberPage) ?? true
        afterLaunch = try c.decodeIfPresent(Bool.self, forKey: .afterLaunch) ?? true
        outside = try c.decodeIfPresent(Bool.self, forKey: .outside) ?? true
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        floating = try c.decodeIfPresent(Bool.self, forKey: .floating) ?? false
        quickLaunch = try c.decodeIfPresent(Bool.self, forKey: .quickLaunch) ?? true
        quickOutside = try c.decodeIfPresent(Bool.self, forKey: .quickOutside) ?? true
        quickNames = false
        quickTitle = false
        quickLink = false
        follow = try c.decodeIfPresent(Bool.self, forKey: .follow) ?? false
        names = try c.decodeIfPresent(Bool.self, forKey: .names) ?? true
        dots = try c.decodeIfPresent(Bool.self, forKey: .dots) ?? true
        search = try c.decodeIfPresent(Bool.self, forKey: .search) ?? true
        animate = try c.decodeIfPresent(Bool.self, forKey: .animate) ?? true
        reduce = try c.decodeIfPresent(Bool.self, forKey: .reduce) ?? false
        gaps = try c.decodeIfPresent(Bool.self, forKey: .gaps) ?? true
        autoAdd = try c.decodeIfPresent(Bool.self, forKey: .autoAdd) ?? false
        localSearch = try c.decodeIfPresent(Bool.self, forKey: .localSearch) ?? false
        backup = try c.decodeIfPresent(Bool.self, forKey: .backup) ?? true
        let legacyDock = try c.decodeIfPresent(Mode.self, forKey: .dockMode)
        let legacyInitial = try c.decodeIfPresent(Mode.self, forKey: .initial)
        let legacyLast = try c.decodeIfPresent(Mode.self, forKey: .last)
        let legacyMenu = try c.decodeIfPresent(Mode.self, forKey: .menuMode)
        if let explicit = try c.decodeIfPresent(Mode.self, forKey: .launchMode) {
            launchMode = explicit
        } else {
            launchMode = legacyDock ?? legacyInitial ?? legacyLast ?? .window
        }
        dockMode = legacyDock ?? launchMode
        menuMode = legacyMenu ?? launchMode
        initial = legacyInitial ?? launchMode
        last = legacyLast ?? launchMode
        language = try c.decodeIfPresent(Int.self, forKey: .language) ?? 0
        appearance = try c.decodeIfPresent(Int.self, forKey: .appearance) ?? 0
        material = try c.decodeIfPresent(Int.self, forKey: .material) ?? 0
        font = try c.decodeIfPresent(Double.self, forKey: .font) ?? 13.0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.25
        roots = try c.decodeIfPresent([URL].self, forKey: .roots) ?? []
        customApps = try c.decodeIfPresent([URL].self, forKey: .customApps) ?? []
        var decodedShortcuts = try c.decodeIfPresent([String: Shortcut].self, forKey: .shortcuts) ?? [:]
        if decodedShortcuts[Self.primaryShortcutKey] == nil {
            for legacyKey in [launchMode.rawValue, "window", "full", "quick"] {
                if let value = decodedShortcuts[legacyKey] {
                    decodedShortcuts[Self.primaryShortcutKey] = value
                    break
                }
            }
        }
        for legacyKey in ["window", "full", "quick"] {
            decodedShortcuts.removeValue(forKey: legacyKey)
        }
        shortcuts = decodedShortcuts
    }
}

struct Draft: Codable, Equatable {
    var quick: Bool
    var layout: Layout
    var aliases: [UUID: String]
}

struct Workspace: Codable, Equatable {
    var preferences = Preferences()
    var presets: [Layout]
    var current: UUID
    var primary: UUID
    var global = Layout.panel(icon: 64)
    var panels: [UUID: Layout] = [:]
    var aliases: [UUID: String] = [:]
    var draft: Draft?
    var known: Set<UUID> = []
    var initialized = false
    var frames: [String: CGRect] = [:]
    var lastPages: [UUID: Int] = [:]

    init() {
        let first = Layout(name: tr("Default"), columns: 0, rows: 0)
        presets = [first]
        current = first.id
        primary = current
    }

    var active: Layout {
        get { presets.first { $0.id == current } ?? presets[0] }
        set { if let i = presets.firstIndex(where: { $0.id == current }) { presets[i] = newValue } }
    }
    var panel: Layout {
        get { preferences.follow ? panels[current] ?? Layout.panel(id: current, icon: 64) : global }
        set { if preferences.follow { panels[current] = newValue } else { global = newValue } }
    }
    var editing: Layout {
        get { draft?.layout ?? active }
        set { if draft != nil { draft?.layout = newValue } else { active = newValue } }
    }

    func displayName(for preset: Layout) -> String {
        if preset.id == primary && isBuiltInDefaultPresetName(preset.name) {
            return tr("Default")
        }
        return preset.name
    }

    // An empty user preset, a saved draft or even an explicit gap is intentional.
    var awaitingInitialLayout: Bool {
        !initialized && presets.count == 1 && draft == nil && known.isEmpty &&
            !active.locked && active.hidden.isEmpty && active.pages == [[]]
    }

    mutating func reconcile(_ records: [AppRecord], reset: Bool = false) {
        guard draft == nil else { return }
        let apps = records.filter { $0.available && !$0.filtered }.sorted(by: InitialLayout.precedes)
        guard !apps.isEmpty else { return }
        if awaitingInitialLayout || reset {
            guard !active.locked else { return }
            var layout = active
            layout.pages = InitialLayout.pages(for: apps)
            layout.pageOrigins = Array(repeating: .manual, count: layout.pages.count)
            layout.defaultPage = 0
            layout.hidden = []
            lastPages[current] = nil
            active = layout
        } else if preferences.autoAdd && !active.locked {
            let excluded = known.union(active.hidden).union(active.appIDs)
            let additions = apps.map(\.id).filter { !excluded.contains($0) }
            if !additions.isEmpty { active.move(additions, to: .end(active.pages.count - 1)) }
        }
        known.formUnion(apps.map(\.id))
        initialized = true
    }

    mutating func begin(quick: Bool, empty: Bool) {
        guard draft == nil else { return }
        var layout = quick ? panel : active
        layout.ensureOriginsAligned()
        if empty {
            layout.pages = [[]]
            layout.pageOrigins = [.manual]
            layout.hidden = []
            layout.defaultPage = 0
        } else if !quick {
            // Directly curate the finished layout ("成品页") in place: preserve 100% of existing
            // pages, apps, folders, and gaps without yanking pages back into Unorganized.
            if layout.pages.isEmpty {
                layout.pages = [[]]
            }
            layout.pageOrigins = Array(repeating: .manual, count: layout.pages.count)
            layout.defaultPage = min(layout.defaultPage, max(0, layout.pages.count - 1))
        }
        draft = Draft(quick: quick, layout: layout, aliases: aliases)
    }

    /// Commits the draft. For the main launcher, strips any blank pages (trailing or intermediate)
    /// and saves ONLY the pages curated on the canvas — leaving unplaced apps in the Unorganized pool.
    mutating func finish() {
        guard let d = draft else { return }
        var committed = d.layout
        committed.ensureOriginsAligned()
        if !d.quick {
            var nonBlankPages: [[Tile]] = []
            var nonBlankOrigins: [PageOrigin] = []
            for i in committed.pages.indices {
                let page = committed.pages[i]
                if page.contains(where: { !$0.isGap }) {
                    nonBlankPages.append(page)
                    nonBlankOrigins.append(.manual)
                }
            }
            if nonBlankPages.isEmpty {
                committed.pages = [[]]
                committed.pageOrigins = [.manual]
            } else {
                committed.pages = nonBlankPages
                committed.pageOrigins = nonBlankOrigins
            }
            committed.defaultPage = min(committed.defaultPage, max(0, committed.pages.count - 1))
        }
        if d.quick { panel = committed } else { active = committed }
        aliases = d.aliases
        draft = nil
    }

    func valid() -> Bool {
        let ids = Set(presets.map(\.id))
        let p = preferences
        func validPanel(_ l: Layout) -> Bool {
            l.valid() && l.pages.count == 1 && !l.pages[0].contains { $0.isFolder || $0.isGap }
        }
        guard p.dock || p.status, (0...(AppLanguage.allCases.count - 1)).contains(p.language), (0...2).contains(p.appearance),
              (0...5).contains(p.material), (10...20).contains(p.font), (0...1).contains(p.opacity),
              ids.count == presets.count, ids.contains(current), ids.contains(primary),
              presets.allSatisfy({ $0.valid() }), validPanel(global),
              Set(panels.keys).isSubset(of: ids), panels.values.allSatisfy(validPanel) else { return false }
        if let d = draft { return d.quick ? validPanel(d.layout) && d.layout.id == panel.id : d.layout.valid() && d.layout.id == current }
        return true
    }

    /// Returns true only when meaningful layout data changed (presets, tile placement, folders,
    /// panel contents, aliases, hidden set, or grid dimensions). Visual sliders, opacity,
    /// window frame drags, and last-page memory do NOT trigger automatic backups.
    static func hasSubstantiveLayoutChange(_ lhs: Workspace, _ rhs: Workspace) -> Bool {
        if lhs.current != rhs.current || lhs.primary != rhs.primary { return true }
        if lhs.aliases != rhs.aliases { return true }
        if lhs.presets.map(\.structuralSignature) != rhs.presets.map(\.structuralSignature) { return true }
        if lhs.global.structuralSignature != rhs.global.structuralSignature { return true }
        if lhs.panels.mapValues(\.structuralSignature) != rhs.panels.mapValues(\.structuralSignature) { return true }
        return false
    }
}

struct PresetFile: Codable {
    var layout: Layout
    var panel: Layout?
    var aliases: [UUID: String]
    var applications: [UUID: String]
    func valid() -> Bool {
        layout.valid() && (panel.map { $0.valid() && $0.pages.count == 1 &&
            !$0.pages[0].contains { $0.isGap || $0.isFolder } } ?? true)
    }
    // Only rebind a unique bundle match; never launch a path supplied by an import.
    func resolved(using records: [UUID: AppRecord]) -> PresetFile {
        let byBundle = Dictionary(grouping: records.values, by: \.bundleID)
        var result = self
        var used = Set(applications.keys)
        var mapping = [UUID: UUID]()
        for (id, bundle) in applications where records[id] == nil && !bundle.isEmpty {
            guard let matches = byBundle[bundle], matches.count == 1, used.insert(matches[0].id).inserted else { continue }
            mapping[id] = matches[0].id
        }
        func map(_ id: UUID) -> UUID { mapping[id] ?? id }
        func update(_ layout: Layout) -> Layout {
            var l = layout
            l.id = UUID()
            l.pages = l.pages.map { page in page.map { tile in
                var t = tile
                if !t.isGap && !t.isFolder { t.id = map(t.id) }
                t.children = t.children.map(map)
                return t
            }}
            l.ensureOriginsAligned()
            l.hidden = Set(l.hidden.map(map))
            return l
        }
        result.layout = update(layout)
        result.panel = panel.map(update)
        result.aliases = [:]
        for (id, value) in aliases { result.aliases[map(id)] = value }
        return result
    }
}
