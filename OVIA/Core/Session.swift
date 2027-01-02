import SwiftUI
import Combine

struct QuickEditLayoutGeometry: Equatable {
    var canvasSize: CGSize = .zero
    var bubbleSize: CGSize = .zero
    var bubbleOrigin: CGPoint = .zero
    var bubbleTip: CGFloat = 0
}

@MainActor
final class Session: ObservableObject {
    @Published var state: Workspace
    @Published var selection: [UUID] = []
    @Published var folder: UUID?
    @Published var page = 0
    @Published var revealSearch = false
    @Published var libraryQuery = ""
    @Published var query = ""
    @Published var fullScreenSafeTop: CGFloat = 0
    @Published var mode: Mode = .window
    @Published var geometry = PanelGeometry(screen:.zero,visible:.zero,point:.zero,size:.zero)
    @Published var quickEditGeometry = QuickEditLayoutGeometry()
    @Published var panelAnchorSource: DockAnchorSource = .dockModelEstimated
    @Published var autoRenameFolderID: UUID?
    @Published var issue: String?
    @Published var history: [URL] = []
    @Published var isRefreshingApps = false
    @Published var didJustRefreshApps = false
    @Published var showRefreshHUD = false
    let index: ApplicationIndex
    let directory: URL
    let store: LayoutStore<Workspace>
    let io = DispatchQueue(label:"OVIA.Layout",qos:.userInitiated)
    var tokens = Set<AnyCancellable>()
    var previous: [Layout] = [], future: [Layout] = []
    var pending: DispatchWorkItem?
    private var refreshFeedbackTask: Task<Void, Never>?
    private var refreshFeedbackGeneration: UInt64 = 0
    var loadFailed = false
    var savingError = false
    var pageBeforeSearch = 0
    var capacity = 1
    weak var host: Controller?
    var prefs: Preferences { state.preferences }
    var editing: Bool { state.draft != nil }
    var quick: Bool { state.draft?.quick ?? (mode == .quick) }
    var layout: Layout {
        get { editing ? state.editing : quick ? state.panel : state.active }
        set { if editing { state.editing = newValue } else if quick { state.panel = newValue } else { state.active = newValue } }
    }
    var aliases: [UUID:String] { state.draft?.aliases ?? state.aliases }
    var motion: Bool { prefs.animate && !prefs.reduce && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(directory:URL) {
        self.directory = directory
        index = ApplicationIndex(directory:directory.appendingPathComponent("Catalog"))
        store = LayoutStore(
            directory: directory,
            validate: { $0.valid() },
            autoBackupMinInterval: 300,
            isSubstantiveChange: Workspace.hasSubstantiveLayoutChange
        )
        state = Workspace()
        do {
            if var loaded = try store.load() {
                if !loaded.preferences.rememberPreset && loaded.draft == nil { loaded.current = loaded.primary }
                state = loaded
            }
            setLanguage(prefs.language)
            if store.recoveredFrom != nil { issue = tr("Recovered the most recent valid backup.") }
        } catch {
            loadFailed = true
            issue = tr("Cannot read layouts. Saving is suspended to protect the original.")
        }
    }

    func start() {
        index.$ready.filter { $0 }.sink { [weak self] _ in self?.reconcile() }.store(in:&tokens)
        index.$records.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.index.ready else { return }
            self.reconcile()
        }.store(in:&tokens)
        index.$errorMessage.compactMap { $0 }.sink { [weak self] in self?.issue = $0 }.store(in:&tokens)
        $state.dropFirst().removeDuplicates().sink { [weak self] value in self?.schedule(value) }.store(in:&tokens)
        index.start(roots:prefs.roots, customApps:prefs.customApps)
    }

    func reconcile() {
        guard !editing, !loadFailed else { return }
        let first = state.awaitingInitialLayout
        var next = state
        next.reconcile(Array(index.records.values))
        guard next != state else { return }
        state = next
        if first { saveNow() }
    }

    func saveNow() {
        pending?.cancel()
        guard !loadFailed, !state.awaitingInitialLayout else { return }
        write(state)
    }

    func schedule(_ value:Workspace) {
        pending?.cancel()
        guard !loadFailed, !value.awaitingInitialLayout else { return }
        let task = DispatchWorkItem { [weak self] in self?.write(value) }
        pending = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:task)
    }

    private func write(_ value:Workspace) {
        let job = DispatchWorkItem { [weak self,store] in
            do {
                try store.save(value,automatic:value.preferences.backup)
                DispatchQueue.main.async { self?.savingError = false }
            } catch {
                DispatchQueue.main.async {
                    if self?.savingError == false { self?.issue = tr("Save failed. Your last disk copy is protected.") }
                    self?.savingError = true
                }
            }
        }
        io.async(execute:job)
    }

    @discardableResult func flush() -> Bool {
        pending?.cancel()
        guard !loadFailed else { return false }
        if state.awaitingInitialLayout { return true }
        do {
            let value = state
            try io.sync { try store.save(value,automatic:value.preferences.backup) }
            savingError = false
            return true
        } catch { savingError = true; issue = tr("Save failed. Your last disk copy is protected."); return false }
    }

    func resetNavigation() {
        selection = []; folder = nil; query = ""; revealSearch = false
        page = quick ? 0 : (prefs.rememberPage ? state.lastPages[layout.id] : nil) ?? layout.defaultPage
        previous = []; future = []
    }
    func change(_ block:(inout Layout)->Void) {
        let original = layout
        var result = original
        block(&result)
        guard result != original, result.valid() else { return }
        previous.append(original)
        if previous.count > 60 { previous.removeFirst() }
        future.removeAll()
        layout = result
        selection = []
        if let folder, !result.pages.joined().contains(where:{ $0.id == folder }) { self.folder = nil }
        if quick && editing { host?.resizePanel(animated: true) }
    }
    func undo(redo:Bool) {
        guard !layout.locked, let value = redo ? future.popLast() : previous.popLast() else { return }
        if redo { previous.append(layout) } else { future.append(layout) }
        folder = nil; selection = []; layout = value
        if !quick {
            let slices = GridSlice.split(layout.pages, capacity: max(1, capacity))
            if page >= slices.count { page = max(0, slices.count - 1) }
        }
        if quick && editing { host?.resizePanel(animated: true) }
    }
    func move(_ ids:[UUID], to placement:Placement) {
        move(ids, to: placement, folderID: UUID())
    }
    func move(_ ids:[UUID], to placement:Placement, folderID: UUID) {
        let valid = Set(layout.pages.joined().map(\.id) + layout.appIDs)
        guard ids.allSatisfy({ index.records[$0] != nil || valid.contains($0) }) else { return }
        let keepEmpty = editing && !quick
        let oldSlicesCount = quick ? 1 : GridSlice.split(layout.pages, capacity: max(1, capacity)).count
        change { $0.move(ids, to: placement, allowGaps: !quick && prefs.gaps, folderID: folderID, preserveEmptyPages: keepEmpty) }
        if !quick, capacity > 1, let firstID = ids.first {
            let slices = GridSlice.split(layout.pages, capacity: max(1, capacity))
            if slices.count != oldSlicesCount || page >= slices.count {
                if let landedSlice = slices.firstIndex(where: { slice in
                    slice.items.contains { tile in
                        !tile.isGap && (tile.id == firstID || tile.id == folderID || tile.children.contains(firstID))
                    }
                }) {
                    page = landedSlice
                } else if page >= slices.count {
                    page = max(0, slices.count - 1)
                }
            }
        }
    }
    var hasUnorganizedApps: Bool {
        let placed = Set(layout.appIDs)
        return index.records.values.contains { item in
            item.available && !item.filtered && !layout.hidden.contains(item.id) && !placed.contains(item.id)
        }
    }

    func putAllBackFromLibrary() {
        guard editing, !layout.locked else { return }
        let placed = Set(layout.appIDs)
        let pending = index.records.values.filter { item in
            item.available && !item.filtered && !layout.hidden.contains(item.id) && !placed.contains(item.id)
        }
        let split = InitialLayout.partitionedForPutBack(Array(pending), aliases: aliases)
        let systemIDs = split.system.map(\.id)
        let thirdPartyIDs = split.thirdParty.map(\.id)
        guard !systemIDs.isEmpty || !thirdPartyIDs.isEmpty else { return }
        applyPutAllBack(systemIDs: systemIDs, thirdPartyIDs: thirdPartyIDs, records: index.records)
        libraryQuery = ""
        query = ""
        folder = nil
    }

    func applyPutAllBack(systemIDs: [UUID], thirdPartyIDs: [UUID], records: [UUID: AppRecord]) {
        guard editing, !layout.locked, !systemIDs.isEmpty || !thirdPartyIDs.isEmpty else { return }
        change { draft in
            if quick {
                draft.move(systemIDs + thirdPartyIDs, to: .end(0), allowGaps: false)
                return
            }
            func pageTileKinds(_ tiles: [Tile]) -> (hasSystem: Bool, hasThirdParty: Bool) {
                var hasSys = false
                var hasThird = false
                for tile in tiles where !tile.isGap {
                    let ids = tile.isFolder ? tile.children : [tile.id]
                    for id in ids {
                        if let rec = records[id] {
                            if InitialLayout.isSystemApp(rec) { hasSys = true } else { hasThird = true }
                        }
                    }
                }
                return (hasSys, hasThird)
            }

            if !systemIDs.isEmpty {
                let lastIdx = max(0, draft.pages.count - 1)
                let lastKinds = pageTileKinds(draft.pages[lastIdx])
                let sysTargetPage = lastKinds.hasThirdParty ? draft.pages.count : lastIdx
                draft.move(systemIDs, to: .end(sysTargetPage), allowGaps: prefs.gaps)
            }
            if !thirdPartyIDs.isEmpty {
                let lastIdx = max(0, draft.pages.count - 1)
                let lastKinds = pageTileKinds(draft.pages[lastIdx])
                let lastHasAny = draft.pages[lastIdx].contains { !$0.isGap }
                // Always start third-party apps on a fresh page after system apps.
                let thirdTargetPage = (lastHasAny && (!systemIDs.isEmpty || lastKinds.hasSystem))
                    ? draft.pages.count
                    : lastIdx
                draft.move(thirdPartyIDs, to: .end(thirdTargetPage), allowGaps: prefs.gaps)
            }
        }
    }

    func returnAllToLibrary() {
        guard editing, !layout.locked else { return }
        let ids = layout.appIDs.filter { id in
            guard let item = index.records[id] else { return false }
            return item.available && !item.filtered && !layout.hidden.contains(id)
        }
        guard !ids.isEmpty else { return }
        change { draft in
            draft.remove(ids)
            draft.defaultPage = min(draft.defaultPage, draft.pages.count - 1)
        }
        libraryQuery = ""
        query = ""
        folder = nil
        page = 0
    }

    func add(_ ids:[UUID]) {
        guard !layout.locked else { return }
        let existing = Set(layout.appIDs)
        let fresh = ids.filter { !existing.contains($0) }
        guard !fresh.isEmpty else { return }
        if quick {
            move(fresh, to: .end(0))
            return
        }
        let keepEmpty = editing && !quick
        if editing, let openFolderID = folder,
           let folderTile = layout.pages.joined().first(where: { $0.id == openFolderID && $0.isFolder }) {
            move(fresh, to: .inside(openFolderID, folderTile.children.count))
            return
        }
        if capacity > 1 {
            let cap = max(1, capacity)
            let slices = GridSlice.split(layout.pages, capacity: cap)
            if keepEmpty && page >= slices.count {
                // User scrolled onto the trailing blank Organize page: populate that new page directly!
                let newLogicalPage = layout.pages.count
                change { $0.move(fresh, to: .end(newLogicalPage), allowGaps: false, preserveEmptyPages: true) }
                let updatedSlices = GridSlice.split(layout.pages, capacity: cap)
                if let firstID = fresh.first,
                   let landed = updatedSlices.firstIndex(where: { $0.items.contains { !$0.isGap && $0.id == firstID } }) {
                    page = landed
                }
                return
            }
            let currentIdx = min(max(0, page), max(0, slices.count - 1))
            let slice = slices[currentIdx]
            if let firstGapOffset = slice.items.firstIndex(where: \.isGap) {
                change { $0.move(fresh, to: .slot(slice.logicalPage, slice.start + firstGapOffset), allowGaps: prefs.gaps, preserveEmptyPages: keepEmpty) }
                return
            }
            let insertOffset = slice.start + slice.items.count
            let oldCount = slices.count
            change { $0.move(fresh, to: .slot(slice.logicalPage, insertOffset), allowGaps: false, preserveEmptyPages: keepEmpty) }
            let updatedSlices = GridSlice.split(layout.pages, capacity: cap)
            if slice.items.count < cap {
                page = min(currentIdx, max(0, updatedSlices.count - 1))
            } else if let firstID = fresh.first,
                      updatedSlices.count != oldCount,
                      let landed = updatedSlices.firstIndex(where: { $0.items.contains { !$0.isGap && $0.id == firstID } }) {
                page = landed
            }
            return
        }
        if keepEmpty && page >= layout.pages.count {
            let newLogicalPage = layout.pages.count
            change { $0.move(fresh, to: .end(newLogicalPage), allowGaps: false, preserveEmptyPages: true) }
            page = max(0, layout.pages.count - 1)
            return
        }
        let targetLogicalPage = min(max(0, page), max(0, layout.pages.count - 1))
        change { $0.move(fresh, to: .end(targetLogicalPage), allowGaps: false, preserveEmptyPages: keepEmpty) }
    }
    func remove(_ ids: [UUID]) {
        guard !layout.locked, !ids.isEmpty else { return }
        let keepEmpty = editing && !quick
        change { $0.remove(ids, preserveEmptyPages: keepEmpty) }
    }

    var customAppPathsSet: Set<String> {
        Set(prefs.customApps.map { $0.standardizedFileURL.path.lowercased() })
    }

    func isCustomApp(_ record: AppRecord) -> Bool {
        record.manual || customAppPathsSet.contains(record.path.lowercased())
    }

    private func isCoveredByDefaultOrFolderRoot(_ path: String) -> Bool {
        let roots = (AppDiscovery.defaults + prefs.roots).map(\.path)
        return roots.contains { AppDiscovery.includes($0, path) }
    }

    private static func isMountedVolumeMissing(for path: String) -> Bool {
        let prefix = "/Volumes/"
        guard path.hasPrefix(prefix) else { return false }
        let rest = path.dropFirst(prefix.count)
        guard let slash = rest.firstIndex(of: "/") else { return false }
        let volumeRoot = prefix + String(rest[..<slash])
        return !FileManager.default.fileExists(atPath: volumeRoot)
    }

    /// Prunes genuinely uninstalled entries (whose volume is mounted yet the `.app` no longer exists)
    /// from unlocked layouts while preserving all existing pages, folders, order, and offline external drives.
    func pruneUninstalledEntries() {
        guard !loadFailed, index.ready else { return }
        let staleIDs = Set(index.records.values.compactMap { rec -> UUID? in
            guard !rec.available else { return nil }
            if Self.isMountedVolumeMissing(for: rec.path) { return nil }
            if FileManager.default.fileExists(atPath: rec.path) { return nil }
            return rec.id
        })
        guard !staleIDs.isEmpty else { return }
        let staleList = Array(staleIDs)
        var updated = state
        for i in updated.presets.indices where !updated.presets[i].locked {
            updated.presets[i].remove(staleList, preserveEmptyPages: false)
            updated.presets[i].hidden.subtract(staleIDs)
            updated.presets[i].defaultPage = min(updated.presets[i].defaultPage, max(0, updated.presets[i].pages.count - 1))
        }
        if !updated.global.locked {
            updated.global.remove(staleList, preserveEmptyPages: false)
        }
        for key in Array(updated.panels.keys) {
            if var panelLayout = updated.panels[key], !panelLayout.locked {
                panelLayout.remove(staleList, preserveEmptyPages: false)
                updated.panels[key] = panelLayout
            }
        }
        if var draft = updated.draft, !draft.layout.locked {
            draft.layout.remove(staleList, preserveEmptyPages: !draft.quick)
            draft.layout.hidden.subtract(staleIDs)
            updated.draft = draft
        }
        if updated != state {
            state = updated
            if !quick {
                let slices = GridSlice.split(layout.pages, capacity: max(1, capacity))
                if page >= slices.count { page = max(0, slices.count - 1) }
            }
        }
    }

    /// Manually rescans all system directories, user app folders, and custom app paths,
    /// syncing newly installed apps, pruning uninstalled stale entries, and emitting lightweight feedback.
    func refreshApps(showHUD: Bool = false, completion: (() -> Void)? = nil) {
        guard !isRefreshingApps else { return }
        isRefreshingApps = true
        refreshFeedbackGeneration &+= 1
        refreshFeedbackTask?.cancel()
        refreshFeedbackTask = nil
        didJustRefreshApps = false
        showRefreshHUD = false
        index.clearCache()
        index.updateScope(roots: prefs.roots, customApps: prefs.customApps)
        index.rescan { [weak self] in
            guard let self else {
                completion?()
                return
            }
            self.isRefreshingApps = false
            self.pruneUninstalledEntries()
            self.reconcile()
            self.triggerRefreshFeedback(showHUD: showHUD)
            completion?()
        }
    }

    private func triggerRefreshFeedback(showHUD: Bool) {
        refreshFeedbackTask?.cancel()
        refreshFeedbackGeneration &+= 1
        let generation = refreshFeedbackGeneration
        didJustRefreshApps = true
        showRefreshHUD = showHUD
        refreshFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled, let self, self.refreshFeedbackGeneration == generation else { return }
            self.didJustRefreshApps = false
            self.showRefreshHUD = false
            self.refreshFeedbackTask = nil
        }
    }

    /// Persists user-selected `.app` bundles into `state.json` (`preferences.customApps`) and adds them
    /// immediately to the ApplicationIndex, Library, and (outside Organize Mode) the active launcher layout.
    func addCustomApps(_ urls: [URL], to placement: Placement? = nil, completion: (([UUID]) -> Void)? = nil) {
        guard !urls.isEmpty else {
            completion?([])
            return
        }
        let targetLayoutID = layout.id
        let wasEditing = editing
        let wasQuick = quick
        index.add(urls: urls) { [weak self] ids in
            guard let self else {
                completion?([])
                return
            }
            guard !ids.isEmpty else {
                completion?([])
                return
            }
            var existingKeys = Set(self.state.preferences.customApps.map { $0.standardizedFileURL.path.lowercased() })
            for id in ids {
                if let rec = self.index.records[id] {
                    let key = rec.path.lowercased()
                    if existingKeys.insert(key).inserted {
                        self.state.preferences.customApps.append(URL(fileURLWithPath: rec.path, isDirectory: true))
                    }
                }
            }
            self.index.updateCustomApps(self.state.preferences.customApps)
            self.state.known.formUnion(ids)

            if self.layout.id == targetLayoutID && self.editing == wasEditing && self.quick == wasQuick {
                if let placement {
                    self.move(ids, to: placement)
                } else if !self.editing && !self.state.active.locked {
                    let placed = Set(self.state.active.appIDs)
                    let fresh = ids.filter { !placed.contains($0) && !self.state.active.hidden.contains($0) }
                    if !fresh.isEmpty {
                        let tailPage = max(0, self.state.active.pages.count - 1)
                        self.state.active.move(fresh, to: .end(tailPage), allowGaps: self.prefs.gaps)
                    }
                }
            }
            self.saveNow()
            completion?(ids)
        }
    }

    /// Removes a custom-added app from OVIA's custom list without touching the `.app` file on disk.
    func removeCustomApp(url: URL, completion: (() -> Void)? = nil) {
        let resolvedPath = AppDiscovery.resolveBundleURL(url)?.path ?? AppDiscovery.canonicalFileURL(url).path
        let targets = Set([
            url.standardizedFileURL.path.lowercased(),
            AppDiscovery.canonicalFileURL(url).path.lowercased(),
            resolvedPath.lowercased()
        ])
        let matchingRecords = index.records.values.filter { targets.contains($0.path.lowercased()) }
        state.preferences.customApps.removeAll { u in
            let p = u.standardizedFileURL.path.lowercased()
            let cp = AppDiscovery.canonicalFileURL(u).path.lowercased()
            let rp = AppDiscovery.resolveBundleURL(u)?.path.lowercased() ?? cp
            return targets.contains(p) || targets.contains(cp) || targets.contains(rp)
        }
        let externalRemovableIDs = matchingRecords
            .filter { !isCoveredByDefaultOrFolderRoot($0.path) || !FileManager.default.fileExists(atPath: $0.path) }
            .map(\.id)
        if !externalRemovableIDs.isEmpty {
            let removeSet = Set(externalRemovableIDs)
            for i in state.presets.indices where !state.presets[i].locked {
                state.presets[i].remove(externalRemovableIDs, preserveEmptyPages: false)
                state.presets[i].hidden.subtract(removeSet)
            }
            if !state.global.locked {
                state.global.remove(externalRemovableIDs, preserveEmptyPages: false)
            }
            for key in Array(state.panels.keys) {
                if var pLayout = state.panels[key], !pLayout.locked {
                    pLayout.remove(externalRemovableIDs, preserveEmptyPages: false)
                    state.panels[key] = pLayout
                }
            }
            if var draft = state.draft, !draft.layout.locked {
                draft.layout.remove(externalRemovableIDs, preserveEmptyPages: !draft.quick)
                draft.layout.hidden.subtract(removeSet)
                for id in externalRemovableIDs { draft.aliases[id] = nil }
                state.draft = draft
            }
            for id in externalRemovableIDs { state.aliases[id] = nil }
            state.known.subtract(removeSet)
        }
        saveNow()
        index.removeCustom(urls: [url, URL(fileURLWithPath: resolvedPath, isDirectory: true)]) {
            completion?()
        }
    }

    func removeCustomApp(id: UUID, completion: (() -> Void)? = nil) {
        guard let record = index.records[id] else {
            completion?()
            return
        }
        removeCustomApp(url: URL(fileURLWithPath: record.path, isDirectory: true), completion: completion)
    }

    func addFiles(_ urls:[URL], to placement:Placement? = nil) {
        let target = layout.id, draft = editing, panel = quick
        index.add(urls:urls) { [weak self] ids in
            guard let self else { return }
            var existingKeys = Set(self.state.preferences.customApps.map { $0.standardizedFileURL.path.lowercased() })
            for id in ids {
                if let rec = self.index.records[id], !self.isCoveredByDefaultOrFolderRoot(rec.path) {
                    let key = rec.path.lowercased()
                    if existingKeys.insert(key).inserted {
                        self.state.preferences.customApps.append(URL(fileURLWithPath: rec.path, isDirectory: true))
                    }
                }
            }
            self.index.updateCustomApps(self.state.preferences.customApps)
            guard self.layout.id == target, draft == self.editing, panel == self.quick else {
                self.saveNow()
                return
            }
            if let placement { self.move(ids,to:placement) } else { self.add(ids) }
            self.saveNow()
        }
    }
    func title(_ id:UUID) -> String {
        aliases[id] ?? index.records[id]?.name ?? tr("Unavailable")
    }
    func open(_ id:UUID) {
        if editing { selection = [id]; return }
        index.launch(id) { [weak self] in self?.issue = $0 }
        if quick ? prefs.quickLaunch : (mode == .full || (!prefs.pinned && prefs.afterLaunch)) { host?.dismiss() }
    }
    func zoom(_ delta: Double) {
        layout.icon = delta == 0 ? (quick ? 64 : 80) : min(160,max(40,layout.icon+delta))
    }
}
