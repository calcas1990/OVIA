import SwiftUI
import UniformTypeIdentifiers

struct LibraryWindow: View {
    @ObservedObject var s: Session
    var body: some View {
        LibraryView(index: s.index,
                    query: $s.libraryQuery,
                    layout: s.layout,
                    aliases: s.aliases,
                    add: s.add,
                    remove: { ids in s.remove(ids) },
                    files: { s.addFiles($0) },
                    unhide: { ids in
            if !s.layout.locked { s.change { $0.hidden.subtract(ids) } }
        },
                    motion: s.motion,
                    quickOrganize: s.quick,
                    organizerSession: s)
            .id(s.prefs.language)
    }
}

extension Controller {
    func organize(quick: Bool, empty: Bool = false) {
        if s.editing { foreground(); return }
        if empty && (quick ? s.state.panel : s.state.active).locked { inform(tr("Layout locked")); return }
        remember()
        if empty { checkpointAsync() }
        s.state.begin(quick: quick, empty: empty)
        s.saveNow()
        resume()
    }

    func resume() {
        closeSurfaces()
        s.libraryQuery = ""
        s.resetNavigation()
        let screen = Windows.display

        if s.quick {
            s.mode = .quick
            quickEditCanvasCols = 0
            quickEditCanvasRows = 0
            let seedScreen = NSScreen.main ?? screen
            let live = resolveLiveQuickEditAnchor(for: seedScreen)
            let liveScreen = live.screen
            let side = live.side
            let initialRefAnchor = live.refAnchor
            let activeVisible = liveScreen.visibleFrame
            let resolved = computeQuickEditPlacement(screen: liveScreen, side: side, refAnchor: initialRefAnchor)
            s.geometry = PanelGeometry(placement: resolved.bubblePlacement)
            s.quickEditGeometry = resolved.editGeo
            let canvasFrame = resolved.canvasBodyFrame

            let libFrame: CGRect
            let haloClearance = QuickPanelPositioner.haloInset + 16
            switch side {
            case .bottom:
                let libW = min(560, max(380, activeVisible.width * 0.44))
                // canvasFrame already pre-allocates 2 rows + toolbar capsule, so placing Unorganized
                // above canvasFrame.maxY + haloClearance guarantees zero overlap during 1→2 row edits.
                let desiredMinY = canvasFrame.maxY + haloClearance
                let libMinY = min(activeVisible.maxY - 344, max(activeVisible.minY + 24, desiredMinY))
                let libH = min(500, max(320, activeVisible.maxY - libMinY - 24))
                let libX = min(max(activeVisible.midX - libW * 0.5, activeVisible.minX + 16), activeVisible.maxX - libW - 16)
                libFrame = fit(CGRect(x: libX, y: libMinY, width: libW, height: libH), activeVisible)
            case .left:
                let libW = min(460, max(360, activeVisible.width * 0.36))
                let libX = min(canvasFrame.maxX + haloClearance, activeVisible.maxX - libW - 16)
                let libH = min(560, activeVisible.height * 0.72)
                libFrame = fit(CGRect(x: libX, y: activeVisible.midY - libH * 0.5, width: libW, height: libH), activeVisible)
            case .right:
                let libW = min(460, max(360, activeVisible.width * 0.36))
                let libX = max(activeVisible.minX + 16, canvasFrame.minX - haloClearance - libW)
                let libH = min(560, activeVisible.height * 0.72)
                libFrame = fit(CGRect(x: libX, y: activeVisible.midY - libH * 0.5, width: libW, height: libH), activeVisible)
            }

            let libWindow = Windows.make(.window, frame: libFrame, title: tr("Unorganized"))
            libWindow.minSize = NSSize(width: 340, height: 320)
            if let glass = libWindow as? GlassWindow {
                glass.updateGlassAppearance(material: s.prefs.material, tintOpacity: s.prefs.opacity)
            }
            let content = NSHostingView(rootView: LibraryWindow(s: s))
            content.sizingOptions = []
            libWindow.installContent(content)
            libWindow.delegate = self
            library = libWindow

            let panelWindow = surface(.quick, frame: QuickPanelPositioner.windowFrame(for: canvasFrame))
            (panelWindow as? NSPanel)?.isFloatingPanel = false
            panelWindow.level = .normal
            (panelWindow as? LauncherPanel)?.interactiveHitRects = resolved.hitRects
            (panelWindow as? LauncherPanel)?.resetSetFrameCallCount()
            main = panelWindow
            quickEditAnchor = initialRefAnchor
            lastQuickTargetFrame = panelWindow.frame
            _ = startQuickPanelTracking(liveScreen, dockClickHint: nil)
            // Keep pre-allocated Organize geometry and zero-setFrame counter intact after arming tracker
            s.geometry = PanelGeometry(placement: resolved.bubblePlacement)
            s.quickEditGeometry = resolved.editGeo
            (panelWindow as? LauncherPanel)?.resetSetFrameCallCount()
            reveal(libWindow)
            foreground()
            return
        }

        s.mode = .window
        var initialLibFrame = restored("library", screen: screen)
        if initialLibFrame.width < 480 {
            initialLibFrame.size.width = min(screen.visibleFrame.width, 480)
            initialLibFrame = fit(initialLibFrame, screen.visibleFrame)
        }
        let libWindow = Windows.make(.window, frame: initialLibFrame, title: tr("Unorganized"))
        libWindow.minSize = NSSize(width: 480, height: 420)
        if let glass = libWindow as? GlassWindow {
            glass.updateGlassAppearance(material: s.prefs.material, tintOpacity: s.prefs.opacity)
        }
        let content = NSHostingView(rootView: LibraryWindow(s: s))
        content.sizingOptions = []
        libWindow.installContent(content)
        libWindow.delegate = self
        library = libWindow
        main = surface(.window, frame: restored("edit", screen: screen))
        reveal(libWindow)
        foreground()
    }

    func cancelEdit() {
        guard s.editing else { return }
        if confirm(tr("Discard this draft?"), confirmTitle: tr("Discard Changes"), cancelTitle: tr("Keep Organizing")) {
            endEdit(save: false)
        }
    }

    func endEdit(save: Bool, asNew: String? = nil) {
        guard let draft = s.state.draft else { return }

        if save, let name = asNew {
            var temp = s.state
            temp.finish()
            var savedLayout = temp.active
            savedLayout.name = name
            savedLayout.id = UUID()
            s.state.presets.append(savedLayout)
            s.state.current = savedLayout.id
            s.state.aliases = draft.aliases
            s.state.draft = nil
        } else if save {
            s.state.finish()
        } else {
            s.state.draft = nil
        }
        if save && !draft.quick { s.state.initialized = true }
        s.saveNow()
        closeSurfaces()
        s.reconcile()
        menus()
        if draft.quick && s.state.panel.appIDs.isEmpty {
            // Keep clean state without re-entering an empty panel loop.
            return
        }
        show(draft.quick ? .quick : s.prefs.launchMode == .quick ? .window : s.prefs.launchMode)
    }

    func select(_ id: UUID) {
        guard !s.editing, s.state.presets.contains(where: { $0.id == id }) else { return }
        remember()
        s.state.current = id
        s.resetNavigation()
        menus()
    }

    func newPreset(copy: Bool) {
        guard !s.editing, let name = ask(copy ? tr("Duplicate Preset") : tr("New Preset")), !name.isEmpty else { return }
        var layout = copy ? s.state.active : Layout(columns: 0, rows: 0)
        layout.name = name
        layout.id = UUID()
        if copy, var panel = s.state.panels[s.state.current] {
            panel.id = UUID()
            s.state.panels[layout.id] = panel
        }
        s.state.presets.append(layout)
        s.state.initialized = true
        select(layout.id)
        if main == nil || s.quick { show(.window) }
    }

    func deletePreset() {
        guard !s.editing, s.state.presets.count > 1,
              confirm(tr("Delete this preset?"), confirmTitle: tr("Delete Preset")) else { return }
        checkpointAsync()
        let id = s.state.current
        s.state.presets.removeAll { $0.id == id }
        s.state.preferences.shortcuts[id.uuidString] = nil
        s.state.panels[id] = nil
        s.state.lastPages[id] = nil
        if s.state.primary == id { s.state.primary = s.state.presets[0].id }
        s.state.current = s.state.primary
        s.resetNavigation()
        menus()
    }

    func checkpointAsync(_ snapshot: Workspace? = nil) {
        let value = snapshot ?? s.state
        let store = s.store
        let job = DispatchWorkItem { [weak self, store] in
            do {
                try store.backup(value)
                let items = store.history()
                DispatchQueue.main.async { self?.s.history = items }
            } catch {
                DispatchQueue.main.async { self?.inform(tr("Backup failed")) }
            }
        }
        s.io.async(execute: job)
    }

    func backup() { checkpointAsync() }
    func refreshHistory() {
        let store = s.store
        let job = DispatchWorkItem { [weak self, store] in
            let items = store.history()
            DispatchQueue.main.async { self?.s.history = items }
        }
        s.io.async(execute: job)
    }

    func clearHistory() {
        guard !s.editing, !s.history.isEmpty,
              confirm(tr("Clear all history snapshots? This cannot be undone."), confirmTitle: tr("Clear History")) else { return }
        let store = s.store
        let job = DispatchWorkItem { [weak self, store] in
            do {
                try store.clearHistory()
                DispatchQueue.main.async { self?.s.history = [] }
            } catch {
                DispatchQueue.main.async { self?.inform(tr("Backup failed")) }
            }
        }
        s.io.async(execute: job)
    }

    func restore(_ url: URL) {
        guard !s.editing,
              confirm(tr("Restore this snapshot? The current state will be backed up."), confirmTitle: tr("Restore Snapshot")) else { return }
        let previous = s.state
        let store = s.store
        let job = DispatchWorkItem { [weak self, store] in
            do {
                let snapshot = try store.read(url)
                try store.backup(previous)
                let items = store.history()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.s.history = items
                    self.s.state = snapshot
                    self.s.saveNow()
                    self.s.index.start(roots: self.s.prefs.roots, customApps: self.s.prefs.customApps)
                    self.closeSurfaces()
                    if self.s.editing { self.resume() } else { self.show(self.s.prefs.launchMode) }
                }
            } catch {
                DispatchQueue.main.async { self?.inform(tr("Invalid or incompatible data")) }
            }
        }
        s.io.async(execute: job)
    }

    func resetLayout() {
        guard !s.editing, !s.loadFailed, !s.state.active.locked, s.index.ready,
              s.index.records.values.contains(where: { $0.available && !$0.filtered }),
              confirm(tr("Restore all available apps to this layout?"), confirmTitle: tr("Restore Default Layout")) else { return }
        let before = s.state
        checkpointAsync(before)
        var restored = before
        restored.reconcile(Array(s.index.records.values), reset: true)
        s.state = restored
        s.saveNow()
        s.resetNavigation()
    }

    func factoryReset() {
        guard !s.editing,
              confirm(tr("Reset OVIA? A backup will be kept."), confirmTitle: tr("Restore Factory Settings")) else { return }
        checkpointAsync()
        s.state = Workspace()
        s.index.start(roots: [], customApps: [])
        s.resetNavigation()
    }

    func pickRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard AppDiscovery.permitted(url) else { inform(tr("Select an applications folder outside project directories.")); return }
        if !s.prefs.roots.contains(url) { s.state.preferences.roots.append(url) }
        s.index.start(roots: s.prefs.roots, customApps: s.prefs.customApps)
    }

    func pickCustomApps() {
        let panel = NSOpenPanel()
        panel.title = tr("Add Applications")
        panel.prompt = tr("Add")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.resolvesAliases = true
        transitioning = true
        defer { transitioning = false }
        NSApp.activate()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        s.addCustomApps(panel.urls)
    }

    var portable: LayoutStore<PresetFile> {
        LayoutStore(directory: s.directory, validate: { $0.valid() })
    }

    func exportPreset() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OVIA.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let l = s.state.active, quick = s.state.panels[l.id]
        let ids = Set(l.appIDs + (quick?.appIDs ?? [])).union(l.hidden)
        let file = PresetFile(layout: l, panel: quick, aliases: s.state.aliases.filter { ids.contains($0.key) },
                              applications: s.index.records.filter { ids.contains($0.key) }.mapValues(\.bundleID))
        do { try portable.export(file, to: url) } catch { inform(tr("Export failed")) }
    }

    func importPreset() {
        guard !s.editing else { return }
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = [.json]
        guard openPanel.runModal() == .OK, let url = openPanel.url else { return }
        do {
            let file = try portable.read(url).resolved(using: s.index.records)
            guard file.valid() else { throw LayoutStoreError.invalidData }
            let id = file.layout.id
            s.state.presets.append(file.layout)
            s.state.panels[id] = file.panel
            s.state.aliases.merge(file.aliases.filter { file.layout.appIDs.contains($0.key) }) { a, _ in a }
            select(id)
            s.saveNow()
        } catch { inform(tr("Invalid or incompatible data")) }
    }
}
