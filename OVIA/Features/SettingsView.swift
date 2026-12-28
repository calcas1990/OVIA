import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var s: Session
    let host: Controller
    let about: Bool

    @State private var section = 0
    private var zh: Bool { tr("General") == "通用" }

    var body: some View {
        let sections: [(String, OVIAIcon.Glyph)] = [
            ("General", .settings), ("Appearance & Layout", .grid), ("Organize & Presets", .presets),
            ("Shortcuts", .keyboard), ("Data & Backups", .storage), ("About", .about)
        ]
        HStack(spacing: 0) {
            List(selection: $section) {
                ForEach(sections.indices, id: \.self) { i in
                    Label { Text(tr(sections[i].0)) } icon: { OVIAIcon(sections[i].1) }
                        .padding(.vertical, 4).tag(i)
                }
            }
            .listStyle(.sidebar)
            .frame(width: zh ? 164 : 205)
            Divider()
            Group {
                switch section {
                case 1: AppearanceSettingsTab(s: s)
                case 2: OrganizePresetsSettingsTab(s: s, host: host)
                case 3: ShortcutsSettingsTab(s: s, host: host)
                case 4: DataBackupsSettingsTab(s: s, host: host)
                case 5: AboutSettingsTab()
                default: GeneralSettingsTab(s: s)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .modifier(ElasticOverScrollModifier(enabled: s.motion, resetToken: section))
            .animation(s.motion ? .easeOut(duration: 0.14) : nil, value: section)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.always, axes: .vertical)
        .onAppear { if about { section = 5 } }
        .onChange(of: about) { if about { section = 5 } }
        .onChange(of: section) { if section == 4 { host.refreshHistory() } }
    }
}

// MARK: - 1. 通用

private struct GeneralSettingsTab: View {
    @ObservedObject var s: Session
    private var p: Binding<Preferences> { $s.state.preferences }

    var body: some View {
        Form {
            Section(tr("Launch Mode")) {
                LaunchModePicker(selection: p.launchMode)
                    .padding(.vertical, 6)
            }
            Section {
                LoginSwitch()
                Toggle(tr("Keep running in the background"), isOn: p.resident)
                Toggle(tr("Show Dock icon"), isOn: p.dock)
                    .disabled(!s.prefs.status)
                Toggle(tr("Show menu bar icon"), isOn: p.status)
                    .disabled(!s.prefs.dock)
                if !s.prefs.dock {
                    Text(tr("The Dock shortcut is unavailable while its icon is hidden."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section(tr("Default collapse behavior")) {
                Toggle(tr("Dismiss after opening an app"), isOn: p.afterLaunch)
                    .disabled(s.prefs.pinned)
                Toggle(tr("Dismiss on focus loss"), isOn: p.outside)
                    .disabled(s.prefs.pinned)
            }
            Section {
                Picker(tr("Language"), selection: Binding(
                    get: { s.prefs.language },
                    set: { setLanguage($0); s.state.preferences.language = $0 }
                )) {
                    Text(tr("System")).tag(0)
                    Text("简体中文").tag(1)
                    Text("English").tag(2)
                }
            }
        }
    }
}

// MARK: - 2. 外观与布局

private struct AppearanceSettingsTab: View {
    @ObservedObject var s: Session
    private var p: Binding<Preferences> { $s.state.preferences }

    var body: some View {
        Form {
            Section {
                picker("Appearance", p.appearance, ["System", "Light", "Dark"])
                picker("Background", p.material, ["Adaptive", "Transparent", "Light blur", "Standard blur", "Strong blur", "Custom"])
                if s.prefs.material == 5 {
                    Slider(value: p.opacity, in: 0...1) { Text(tr("Tint opacity")) }
                }
            }
            Section {
                LabeledContent(tr("Icon size")) {
                    HStack(spacing: 10) {
                        Slider(value: $s.state.active.icon, in: 56...104)
                            .accessibilityLabel(tr("Icon size"))
                        Text("\(Int(s.state.active.icon.rounded())) pt")
                            .monospacedDigit()
                            .frame(width: 46, alignment: .trailing)
                        Button(tr("Reset")) { s.state.active.icon = 72 }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                    }
                }
                picker("Density", $s.state.active.density, ["Compact", "Balanced", "Spacious"])
                tracks("Columns", $s.state.active.columns, defaultValue: Layout.defaultColumns)
                tracks("Rows", $s.state.active.rows, defaultValue: Layout.defaultRows)
            }
            .disabled(s.editing)
            Section {
                Toggle(tr("Show app names"), isOn: p.names)
                Text(tr("Expanded apps always hide names."))
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(tr("Label size")) {
                    HStack(spacing: 8) {
                        Text("\(Int(s.prefs.font)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Stepper("", value: p.font, in: 10...20)
                            .labelsHidden()
                    }
                }
                Toggle(tr("Show search field"), isOn: p.search)
                Toggle(tr("Show page dots"), isOn: p.dots)
            }
            Section {
                Toggle(tr("Animations"), isOn: p.animate)
                Toggle(tr("Reduce motion"), isOn: p.reduce).disabled(!s.prefs.animate)
            }
            Section {
                Toggle(tr("Keep window open"), isOn: p.pinned)
                Toggle(tr("Keep window on top"), isOn: p.floating)
                Toggle(tr("Allow empty slots"), isOn: p.gaps)
                Toggle(tr("Remember last page"), isOn: p.rememberPage)
                Toggle(tr("Search only the current layout"), isOn: p.localSearch)
            }
        }
    }

    private func tracks(_ title: String, _ count: Binding<Int>, defaultValue: Int) -> some View {
        Picker(tr(title), selection: count) {
            Text(tr("Default") + " (\(defaultValue) / \(defaultValue + 1))").tag(0)
            ForEach(2...12, id: \.self) { Text(String($0)).tag($0) }
        }
    }

    private func picker(_ title: String, _ selection: Binding<Int>, _ options: [String]) -> some View {
        Picker(tr(title), selection: selection) {
            ForEach(options.indices, id: \.self) { Text(tr(options[$0])).tag($0) }
        }
    }
}

// MARK: - 3. 整理与预设

private struct OrganizePresetsSettingsTab: View {
    @ObservedObject var s: Session
    let host: Controller
    private var p: Binding<Preferences> { $s.state.preferences }

    var body: some View {
        Form {
            Section {
                SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: [
                    .init(tr("Organize Current Layout"), icon: .organize) { host.organize(quick: false, empty: false) },
                    .init(tr("Start from Scratch"), icon: .add) { host.organize(quick: false, empty: true) },
                    .init(tr("Edit Expanded Apps…"), icon: .panel) { host.organize(quick: true, empty: false) }
                ])
                .disabled(s.editing)
                Toggle(tr("Use a separate panel for each preset"), isOn: p.follow)
                    .disabled(s.editing)
                Toggle(isOn: $s.state.active.locked) {
                    Label { Text(tr("Lock layout")) } icon: { OVIAIcon(s.state.active.locked ? .lock : .unlock) }
                }
                .disabled(s.editing)
                Toggle(tr("Add newly installed apps to the current layout"), isOn: p.autoAdd)
            }
            Section(tr("Presets")) {
                ForEach(s.state.presets) { preset in
                    HStack {
                        OVIAIcon(preset.id == s.state.current ? .done : .empty)
                            .foregroundStyle(preset.id == s.state.current ? Color.accentColor : Color.secondary)
                        Text(preset.name)
                        if preset.id == s.state.primary {
                            Text(tr("Default")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("Open")) { host.select(preset.id) }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .disabled(preset.id == s.state.current || s.editing)
                    }
                }
                SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: [
                    .init(tr("New Preset"), icon: .add) { host.newPreset(copy: false) },
                    .init(tr("Duplicate Preset")) { host.newPreset(copy: true) },
                    .init(tr("Rename"), icon: .edit) {
                        if let name = host.ask(tr("Rename"), value: s.state.active.name), !name.isEmpty {
                            s.state.active.name = name
                            host.menus()
                        }
                    },
                    .init(tr("Set as Default"), disabled: s.state.primary == s.state.current) {
                        s.state.primary = s.state.current
                    },
                    .init(tr("Save As…")) {
                        if let name = host.ask(tr("New Preset")), !name.isEmpty {
                            var copy = s.state.active
                            copy.id = UUID()
                            copy.name = name
                            s.state.presets.append(copy)
                            host.select(copy.id)
                        }
                    },
                    .init(tr("Delete Preset"), icon: .delete, role: .destructive, disabled: s.state.presets.count == 1) {
                        host.deletePreset()
                    }
                ])
                .disabled(s.editing)
            }
            Section {
                SettingsAction(tr("Reset current layout…"), icon: .restore) { host.resetLayout() }
                    .disabled(s.editing || !s.index.ready || s.state.active.locked)
            }
        }
    }
}

// MARK: - 4. 唤起（全局快捷键 + 触控板手势）

private struct ShortcutsSettingsTab: View {
    @ObservedObject var s: Session
    let host: Controller
    private var p: Binding<Preferences> { $s.state.preferences }
    @State private var inputMonitoringGranted = TrackpadGestureEngine.hasInputMonitoringPermission

    var body: some View {
        Form {
            Section(tr("Global toggle shortcut")) {
                ShortcutSettings(
                    shortcuts: p.shortcuts,
                    targets: [(Preferences.primaryShortcutKey, tr("Toggle OVIA"))] +
                             s.state.presets.map { ($0.id.uuidString, $0.name) },
                    registrar: host.registrar
                )
            }
            Section(tr("Trackpad gesture")) {
                Toggle(tr("Five-finger pinch to open / spread to dismiss"), isOn: p.trackpadPinchGesture)
                if s.prefs.trackpadPinchGesture && !inputMonitoringGranted {
                    HStack(alignment: .center, spacing: 10) {
                        Text(tr("Input Monitoring permission is required to detect trackpad pinch gestures."))
                            .font(.callout)
                            .foregroundStyle(.orange)
                        Spacer(minLength: 8)
                        Button(tr("Authorize…")) {
                            TrackpadGestureEngine.requestInputMonitoringPermission()
                            TrackpadGestureEngine.openInputMonitoringSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Disable macOS \"Show Desktop\" in System Settings → Trackpad → More Gestures to avoid conflicts with the five-finger spread gesture."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button(tr("Open Trackpad Settings…")) {
                        TrackpadGestureEngine.openTrackpadGestureSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
        }
        .onAppear { inputMonitoringGranted = TrackpadGestureEngine.hasInputMonitoringPermission }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            inputMonitoringGranted = TrackpadGestureEngine.hasInputMonitoringPermission
        }
    }
}

// MARK: - 5. 数据与备份

private struct DataBackupsSettingsTab: View {
    @ObservedObject var s: Session
    let host: Controller
    private var p: Binding<Preferences> { $s.state.preferences }
    @State private var cacheCleared = false
    @State private var resetCacheTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section(tr("Backups")) {
                Toggle(tr("Automatic backups"), isOn: p.backup)
                SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: [
                    .init(tr("Back up now")) { host.backup() },
                    .init(tr("Import preset…"), icon: .importFile, disabled: s.editing) { host.importPreset() },
                    .init(tr("Export preset…"), icon: .exportFile, disabled: s.editing) { host.exportPreset() }
                ])
                LabeledContent(tr("Restore a snapshot…")) {
                    SnapshotMenu(
                        title: tr("Select snapshot…"),
                        items: s.history.map { file in
                            (snapshotLabel(file), { host.restore(file) })
                        }
                    )
                    .disabled(s.editing || s.history.isEmpty)
                }
            }
            Section(tr("App folders")) {
                ForEach(s.prefs.roots, id: \.self) { url in
                    HStack {
                        Text(url.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            s.state.preferences.roots.removeAll { $0 == url }
                            s.index.start(roots: s.prefs.roots)
                        } label: {
                            OVIAIcon(.delete).accessibilityLabel(tr("Stop scanning this folder"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: [
                    .init(tr("Add folder…"), icon: .folder) { host.pickRoot() },
                    .init(tr("Rescan apps"), icon: .refresh) { s.index.rescan() },
                    .init(tr("Clear icon cache"), icon: cacheCleared ? .done : nil) {
                        s.index.clearCache()
                        cacheCleared = true
                        resetCacheTask?.cancel()
                        resetCacheTask = Task {
                            try? await Task.sleep(for: .seconds(2))
                            guard !Task.isCancelled else { return }
                            cacheCleared = false
                        }
                    }
                ])
            }
            Section {
                SettingsActionGrid(preferredColumns: 2, fallbackColumns: 2, items: [
                    .init(tr("Restore default preferences…")) {
                        guard host.confirm(tr("Reset preferences and shortcuts? Layouts, app folders and login items are kept.")) else { return }
                        var defaults = Preferences()
                        defaults.roots = s.prefs.roots
                        setLanguage(defaults.language)
                        s.state.preferences = defaults
                    },
                    .init(tr("Restore factory settings…"), role: .destructive) { host.factoryReset() }
                ])
                .disabled(s.editing)
            }
        }
        .onDisappear {
            resetCacheTask?.cancel()
            resetCacheTask = nil
        }
    }

    private func snapshotLabel(_ file: URL) -> String {
        let name = file.lastPathComponent
        guard let stamp = Double(name.prefix(while: \.isNumber)) else { return name }
        let date = Date(timeIntervalSince1970: stamp / 1_000_000)
        return date.formatted(date: .abbreviated, time: .standard) + " · " +
            (name.contains("_manual_") ? tr("Manual") : tr("Automatic"))
    }
}

// MARK: - 6. 关于

private struct AboutSettingsTab: View {
    var body: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        ScrollView {
            VStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                Image(nsImage: Brand.wordmark).renderingMode(.template).resizable()
                    .scaledToFit().frame(width: 168, height: 64).accessibilityLabel("OVIA")
                Text(tr("Version") + " \(version) (\(build))").foregroundStyle(.secondary)
                Text(tr("An offline app launcher for macOS."))
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        }
    }
}

// MARK: - Equal-width responsive action grid

struct SettingsActionItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: OVIAIcon.Glyph?
    let role: ButtonRole?
    let disabled: Bool
    let action: () -> Void

    init(_ title: String, icon: OVIAIcon.Glyph? = nil, role: ButtonRole? = nil, disabled: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.role = role
        self.disabled = disabled
        self.action = action
    }
}

struct SettingsActionGrid: View {
    let preferredColumns: Int
    let fallbackColumns: Int
    let items: [SettingsActionItem]
    var spacing: CGFloat = 10

    var body: some View {
        if preferredColumns == fallbackColumns {
            grid(columns: preferredColumns)
        } else {
            let minNeeded = SettingsAction.requiredGridWidth(items: items, columns: preferredColumns, spacing: spacing)
            ViewThatFits(in: .horizontal) {
                grid(columns: preferredColumns)
                    .frame(minWidth: minNeeded)
                grid(columns: fallbackColumns)
            }
        }
    }

    private func grid(columns: Int) -> some View {
        let layout = Array(repeating: GridItem(.flexible(), spacing: spacing), count: max(1, columns))
        return LazyVGrid(columns: layout, alignment: .leading, spacing: spacing) {
            ForEach(items) { item in
                SettingsAction(item.title, icon: item.icon, role: item.role, fullWidth: true, action: item.action)
                    .disabled(item.disabled)
            }
        }
    }
}

/// Native bordered button that fills its equal-width grid cell (or fits compactly when requested).
struct SettingsAction: View {
    let title: String
    let icon: OVIAIcon.Glyph?
    let role: ButtonRole?
    let fullWidth: Bool
    let action: () -> Void

    init(_ title: String, icon: OVIAIcon.Glyph? = nil, role: ButtonRole? = nil, fullWidth: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.role = role
        self.fullWidth = fullWidth
        self.action = action
    }

    static func requiredGridWidth(items: [SettingsActionItem], columns: Int, spacing: CGFloat = 10) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = items.map { item -> CGFloat in
            let textW = ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
            return textW + (item.icon != nil ? 21 : 0) + 16
        }.max() ?? 80
        let cols = CGFloat(max(1, columns))
        return widest * cols + spacing * max(0, cols - 1)
    }

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 6) {
                if let icon { OVIAIcon(icon, size: 15) }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .frame(maxWidth: fullWidth ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}

/// Compact native bordered button opening an AppKit NSMenu for snapshot restoration.
private struct SnapshotMenu: View {
    let title: String
    let items: [(String, () -> Void)]
    @State private var anchor: NSView?

    var body: some View {
        Button {
            guard !items.isEmpty, let view = anchor else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            for (index, item) in items.enumerated() {
                let entry = SnapshotMenuItem(title: item.0, actionBlock: item.1)
                entry.tag = index
                menu.addItem(entry)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY + 4), in: view)
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                OVIAIcon(.next, size: 12)
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .background(MenuAnchorView(anchor: $anchor))
    }
}

private final class SnapshotMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, actionBlock: @escaping () -> Void) {
        self.handler = actionBlock
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() {
        handler()
    }
}

private struct MenuAnchorView: NSViewRepresentable {
    @Binding var anchor: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { anchor = view }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchor !== nsView {
            DispatchQueue.main.async { anchor = nsView }
        }
    }
}

// MARK: - Window-scoped elastic overscroll for discrete mouse wheel & short pages

enum ElasticOverScrollMath {
    static func rubberBand(_ delta: CGFloat, maxOffset: CGFloat = 18) -> CGFloat {
        guard delta != 0, maxOffset > 0 else { return 0 }
        let sign: CGFloat = delta < 0 ? -1 : 1
        let magnitude = abs(delta)
        return sign * maxOffset * (1 - (1 / (magnitude / (maxOffset * 2.2) + 1)))
    }
}

private struct ElasticOverScrollModifier: ViewModifier {
    let enabled: Bool
    let resetToken: Int
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @State private var rawOverscroll: CGFloat = 0
    @State private var offsetY: CGFloat = 0
    @State private var settleWork: DispatchWorkItem?

    private var active: Bool { enabled && !systemReduced }

    func body(content: Content) -> some View {
        content
            .offset(y: offsetY)
            .background(ScrollOverScrollBridge(
                active: active,
                onDelta: { delta in
                    settleWork?.cancel()
                    let nextRaw = rawOverscroll + delta
                    // Clamp internal accumulation so release snaps cleanly without long hang.
                    rawOverscroll = max(-160, min(160, nextRaw))
                    offsetY = ElasticOverScrollMath.rubberBand(rawOverscroll, maxOffset: 18)
                    let work = DispatchWorkItem { snapBack() }
                    settleWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
                },
                onEnd: {
                    snapBack()
                },
                onReset: {
                    if rawOverscroll != 0 || offsetY != 0 { snapBack() }
                }
            ))
            .onChange(of: resetToken) { _, _ in
                settleWork?.cancel()
                rawOverscroll = 0
                offsetY = 0
            }
            .onDisappear {
                settleWork?.cancel()
                settleWork = nil
                rawOverscroll = 0
                offsetY = 0
            }
    }

    private func snapBack() {
        settleWork?.cancel()
        settleWork = nil
        rawOverscroll = 0
        guard offsetY != 0 else { return }
        if active {
            withAnimation(.spring(duration: 0.34, bounce: 0.16)) {
                offsetY = 0
            }
        } else {
            offsetY = 0
        }
    }
}

private struct ScrollOverScrollBridge: NSViewRepresentable {
    var active: Bool
    var onDelta: (CGFloat) -> Void
    var onEnd: () -> Void
    var onReset: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.active = active
        view.onDelta = onDelta
        view.onEnd = onEnd
        view.onReset = onReset
    }

    final class MonitorView: NSView {
        var active = true
        var onDelta: ((CGFloat) -> Void)?
        var onEnd: (() -> Void)?
        var onReset: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        private func handle(_ event: NSEvent) {
            guard active, let window, event.window === window else { return }
            let localPoint = convert(event.locationInWindow, from: nil)
            guard bounds.contains(localPoint) else { return }

            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                onEnd?()
                return
            }

            let dy = event.scrollingDeltaY
            guard abs(dy) > abs(event.scrollingDeltaX), dy != 0 else { return }
            guard let scrollView = findScrollView(in: superview ?? self, at: event.locationInWindow) else { return }
            guard let doc = scrollView.documentView else { return }

            let clip = scrollView.contentView.bounds
            let docH = doc.bounds.height
            let shortPage = docH <= clip.height + 1
            let atTop: Bool
            let atBottom: Bool
            if shortPage {
                atTop = true
                atBottom = true
            } else if doc.isFlipped {
                atTop = clip.minY <= 1
                atBottom = clip.maxY >= docH - 1
            } else {
                atTop = clip.maxY >= docH - 1
                atBottom = clip.minY <= 1
            }

            let pullingPastTop = atTop && dy > 0
            let pullingPastBottom = atBottom && dy < 0
            let isDiscreteWheel = !event.hasPreciseScrollingDeltas && event.phase.isEmpty
            let isShortTrackpad = shortPage && event.momentumPhase.isEmpty && !event.phase.isEmpty

            if (pullingPastTop || pullingPastBottom) && (isDiscreteWheel || isShortTrackpad) {
                let scaled = isDiscreteWheel ? dy * 11 : dy
                onDelta?(scaled)
            } else if !shortPage && !atTop && !atBottom {
                onReset?()
            }
        }

        private func findScrollView(in root: NSView, at windowPoint: NSPoint) -> NSScrollView? {
            for child in root.subviews.reversed() {
                let point = child.convert(windowPoint, from: nil)
                if child.bounds.contains(point), let hit = findScrollView(in: child, at: windowPoint) {
                    return hit
                }
            }
            if let sv = root as? NSScrollView {
                let point = sv.convert(windowPoint, from: nil)
                return sv.bounds.contains(point) ? sv : nil
            }
            return nil
        }
    }
}

// MARK: - Three Mutually Exclusive Launch Mode Thumbnails

private struct LaunchModePicker: View {
    @Binding var selection: Mode

    private let modes: [Mode] = [.full, .window, .quick]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(modes, id: \.self) { mode in
                Button {
                    selection = mode
                } label: {
                    VStack(spacing: 8) {
                        LaunchModeThumbnail(mode: mode)
                            .frame(height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selection == mode ? Color.accentColor : Color.primary.opacity(0.14),
                                                  lineWidth: selection == mode ? 2 : 0)
                            }
                        Text(mode.title)
                            .font(.callout.weight(selection == mode ? .semibold : .regular))
                            .foregroundStyle(selection == mode ? Color.accentColor : Color.primary)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == mode ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

private struct LaunchModeThumbnail: View {
    let mode: Mode

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.16), Color.secondary.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            switch mode {
            case .full:
                VStack(spacing: 6) {
                    Capsule().fill(.white.opacity(0.55)).frame(width: 48, height: 7)
                    miniGrid(cols: 7, rows: 5, dotSize: 7, spacing: 4)
                    HStack(spacing: 3) {
                        Circle().fill(.white.opacity(0.9)).frame(width: 3, height: 3)
                        Circle().fill(.white.opacity(0.4)).frame(width: 3, height: 3)
                    }
                }
                .padding(8)

            case .window:
                VStack {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.white.opacity(0.5), lineWidth: 0.75)
                            }
                        VStack(spacing: 5) {
                            HStack(spacing: 3) {
                                Circle().fill(.red.opacity(0.85)).frame(width: 4, height: 4)
                                Circle().fill(.yellow.opacity(0.85)).frame(width: 4, height: 4)
                                Circle().fill(.green.opacity(0.85)).frame(width: 4, height: 4)
                                Spacer()
                                Capsule().fill(.primary.opacity(0.14)).frame(width: 34, height: 6)
                                Spacer()
                                Color.clear.frame(width: 18, height: 4)
                            }
                            .padding(.horizontal, 6)
                            .padding(.top, 5)
                            miniGrid(cols: 6, rows: 4, dotSize: 7, spacing: 4)
                                .padding(.horizontal, 10)
                            Spacer(minLength: 2)
                        }
                    }
                    .frame(width: 108, height: 68)
                }

            case .quick:
                VStack(spacing: 4) {
                    Spacer(minLength: 4)
                    VStack(spacing: 0) {
                        miniGrid(cols: 3, rows: 2, dotSize: 12, spacing: 6)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(.white.opacity(0.5), lineWidth: 0.75)
                                    }
                            }
                        TrianglePointer()
                            .fill(.ultraThinMaterial)
                            .frame(width: 12, height: 5)
                    }
                    HStack(spacing: 4) {
                        ForEach(0..<5, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(i == 2 ? Color.accentColor : Color.white.opacity(0.6))
                                .frame(width: i == 2 ? 10 : 8, height: i == 2 ? 10 : 8)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background {
                        Capsule().fill(.white.opacity(0.32))
                    }
                    .padding(.bottom, 5)
                }
            }
        }
    }

    private func miniGrid(cols: Int, rows: Int, dotSize: CGFloat, spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: spacing) {
                    ForEach(0..<cols, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: dotSize * 0.28, style: .continuous)
                            .fill(.primary.opacity(0.48))
                            .frame(width: dotSize, height: dotSize)
                    }
                }
            }
        }
    }
}

private struct TrianglePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: CGPoint(x: rect.midX * 0.7, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.midX * 1.3, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
