import SwiftUI
import Combine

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
    @Published var panelAnchorSource: DockAnchorSource = .dockModelEstimated
    @Published var autoRenameFolderID: UUID?
    @Published var issue: String?
    @Published var history: [URL] = []
    let index: ApplicationIndex
    let directory: URL
    let store: LayoutStore<Workspace>
    let io = DispatchQueue(label:"OVIA.Layout",qos:.userInitiated)
    var tokens = Set<AnyCancellable>()
    var previous: [Layout] = [], future: [Layout] = []
    var pending: DispatchWorkItem?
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
        store = LayoutStore(directory:directory, validate:{ $0.valid() })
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
        index.start(roots:prefs.roots)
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
    }
    func undo(redo:Bool) {
        guard !layout.locked, let value = redo ? future.popLast() : previous.popLast() else { return }
        if redo { previous.append(layout) } else { future.append(layout) }
        folder = nil; selection = []; layout = value
    }
    func move(_ ids:[UUID], to placement:Placement) {
        move(ids, to: placement, folderID: UUID())
    }
    func move(_ ids:[UUID], to placement:Placement, folderID: UUID) {
        let valid = Set(layout.pages.joined().map(\.id) + layout.appIDs)
        guard ids.allSatisfy({ index.records[$0] != nil || valid.contains($0) }) else { return }
        change { $0.move(ids,to:placement,allowGaps:!quick && prefs.gaps, folderID:folderID) }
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
        let orderedIDs = InitialLayout.orderedForPutBack(Array(pending), aliases: aliases).map(\.id)
        guard !orderedIDs.isEmpty else { return }
        change { draft in
            let targetPage = max(0, draft.pages.count - 1)
            draft.move(orderedIDs, to: .end(targetPage), allowGaps: !quick && prefs.gaps)
        }
        libraryQuery = ""
        query = ""
        folder = nil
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
        let existing = Set(layout.appIDs)
        move(ids.filter { !existing.contains($0) },to:.end(layout.pages.count-1))
    }
    func addFiles(_ urls:[URL], to placement:Placement? = nil) {
        let target = layout.id, draft = editing, panel = quick
        index.add(urls:urls) { [weak self] ids in
            guard let self, self.layout.id == target, draft == self.editing, panel == self.quick else { return }
            if let placement { self.move(ids,to:placement) } else { self.add(ids) }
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
        layout.icon = delta == 0 ? (quick ? 64 : 80) : min(128,max(40,layout.icon+delta))
    }
}
