import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var s: Session
    let host: Controller
    let about: Bool

    @State private var section = 0

    static func customAppsActionItems(s: Session, host: Controller) -> [SettingsActionItem] {
        [
            .init(tr("Add Applications"), icon: .add) { host.pickCustomApps() },
            .init(s.didJustRefreshApps ? tr("App list refreshed") : tr("Refresh Apps"),
                  icon: s.didJustRefreshApps ? .done : .refresh,
                  disabled: s.isRefreshingApps) {
                s.refreshApps()
            }
        ]
    }

    static func appFoldersActionItems(s: Session, host: Controller, cacheCleared: Bool, onClearCache: @escaping () -> Void) -> [SettingsActionItem] {
        [
            .init(tr("Add folder"), icon: .folder) { host.pickRoot() },
            .init(s.didJustRefreshApps ? tr("App list refreshed") : tr("Refresh Apps"),
                  icon: s.didJustRefreshApps ? .done : .refresh,
                  disabled: s.isRefreshingApps) {
                s.refreshApps()
            },
            .init(tr("Clear icon cache"), icon: cacheCleared ? .done : nil, action: onClearCache)
        ]
    }
    private var sidebarWidth: CGFloat {
        let code = currentLanguageCode()
        if code.hasPrefix("zh") || code == "ko" { return 172 }
        if code == "ja" { return 204 }
        return 216
    }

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
            .frame(width: sidebarWidth)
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
        .id(s.prefs.language)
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
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.nativeName).tag(lang.rawValue)
                    }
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
                    LabeledContent(tr("Tint opacity")) {
                        HStack(spacing: 10) {
                            Slider(value: p.opacity, in: 0...1)
                                .accessibilityLabel(tr("Tint opacity"))
                            Text("\(Int((s.prefs.opacity * 100).rounded()))%")
                                .monospacedDigit()
                                .frame(width: 46, alignment: .trailing)
                        }
                    }
                }
            }
            Section {
                LabeledContent(tr("Icon size")) {
                    HStack(spacing: 10) {
                        Slider(value: $s.state.active.icon, in: 56...160)
                            .accessibilityLabel(tr("Icon size"))
                        Text("\(Int(s.state.active.icon.rounded())) pt")
                            .monospacedDigit()
                            .frame(width: 52, alignment: .trailing)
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
                    .init(tr("Edit Expanded Apps"), icon: .panel) { host.organize(quick: true, empty: false) }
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
            Section(tr("Custom Apps")) {
                let recordsByPath = Dictionary(
                    s.index.records.values.map { ($0.path.lowercased(), $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                ForEach(s.prefs.customApps, id: \.self) { url in
                    let normalizedPath = url.standardizedFileURL.path
                    let matched = recordsByPath[normalizedPath.lowercased()]
                    let displayPath = matched?.path ?? normalizedPath
                    let displayName = matched.map { s.aliases[$0.id] ?? $0.name }
                        ?? url.deletingPathExtension().lastPathComponent
                    let isAvailable = matched?.available ?? false
                    HStack(spacing: 10) {
                        if let matched {
                            AppIconView(record: matched, size: 24)
                        } else {
                            Image(systemName: "questionmark.app")
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(displayName)
                                    .lineLimit(1)
                                if !isAvailable {
                                    Text(tr("Unavailable"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(displayPath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Button(tr("Remove from Custom Apps")) {
                            s.removeCustomApp(url: url)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .contextMenu {
                        if isAvailable {
                            Button(tr("Show in Finder"), icon: .show) {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: displayPath)])
                            }
                        }
                        Button(tr("Remove from Custom Apps"), icon: .delete) {
                            s.removeCustomApp(url: url)
                        }
                    }
                }
                SettingsActionGrid(preferredColumns: 2, fallbackColumns: 2, items: SettingsView.customAppsActionItems(s: s, host: host))
            }
            Section(tr("Presets")) {
                ForEach(s.state.presets) { preset in
                    HStack {
                        OVIAIcon(preset.id == s.state.current ? .done : .empty)
                            .foregroundStyle(preset.id == s.state.current ? Color.accentColor : Color.secondary)
                        Text(s.state.displayName(for: preset))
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
                        if let name = host.ask(tr("Rename"), value: s.state.displayName(for: s.state.active)), !name.isEmpty {
                            s.state.active.name = name
                            host.menus()
                        }
                    },
                    .init(tr("Set as Default"), disabled: s.state.primary == s.state.current) {
                        s.state.primary = s.state.current
                    },
                    .init(tr("Save As")) {
                        if let name = host.ask(tr("New Preset")), !name.isEmpty {
                            var copy = s.state.active
                            copy.id = UUID()
                            copy.name = name
                            s.state.presets.append(copy)
                            host.select(copy.id)
                        }
                    },
                    .init(tr("Delete Preset"), icon: .delete, disabled: s.state.presets.count == 1) {
                        host.deletePreset()
                    }
                ])
                .disabled(s.editing)
            }
            Section {
                SettingsAction(tr("Reset current layout"), icon: .restore) { host.resetLayout() }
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
    @State private var conflicts = TrackpadGestureEngine.currentSystemConflicts()

    private var uniformButtonWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        var titles: [String] = [
            s.prefs.shortcuts[Preferences.primaryShortcutKey]?.label ?? tr("Set shortcut"),
            tr("Authorize"),
            tr("Open Trackpad Settings")
        ]
        for preset in s.state.presets {
            titles.append(s.prefs.shortcuts[preset.id.uuidString]?.label ?? tr("Set shortcut"))
        }
        let widest = titles.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 88
        return max(116, widest + 28)
    }

    var body: some View {
        let buttonWidth = uniformButtonWidth
        Form {
            Section(tr("Global toggle shortcut")) {
                ShortcutSettings(
                    shortcuts: p.shortcuts,
                    targets: [(Preferences.primaryShortcutKey, tr("Toggle OVIA"))] +
                             s.state.presets.map { ($0.id.uuidString, s.state.displayName(for: $0)) },
                    registrar: host.registrar,
                    buttonWidth: buttonWidth
                )
            }
            Section(tr("Trackpad gesture")) {
                TrackpadGesturePreviewCard()
                    .padding(.vertical, 6)
                Toggle(isOn: p.trackpadPinchGesture) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Apps"))
                        Text(tr("Pinch with thumb and three fingers"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                if s.prefs.trackpadPinchGesture && !inputMonitoringGranted {
                    HStack(alignment: .center, spacing: 10) {
                        Text(tr("Input Monitoring permission is required to detect trackpad pinch gestures."))
                            .font(.callout)
                            .foregroundStyle(.orange)
                        Spacer(minLength: 8)
                        SettingsAction(tr("Authorize"), fixedWidth: buttonWidth) {
                            TrackpadGestureEngine.requestInputMonitoringPermission()
                            TrackpadGestureEngine.openInputMonitoringSettings()
                        }
                    }
                }
                conflictBanner
                HStack {
                    Spacer(minLength: 0)
                    SettingsAction(tr("Open Trackpad Settings"), fixedWidth: buttonWidth) {
                        TrackpadGestureEngine.openTrackpadGestureSettings()
                    }
                }
            }
        }
        .onAppear {
            inputMonitoringGranted = TrackpadGestureEngine.hasInputMonitoringPermission
            conflicts = TrackpadGestureEngine.currentSystemConflicts()
            if !host.registrar.conflicts.isEmpty && !host.registrar.isPaused {
                host.registrar.apply(s.prefs.shortcuts)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            inputMonitoringGranted = TrackpadGestureEngine.hasInputMonitoringPermission
            conflicts = TrackpadGestureEngine.currentSystemConflicts()
            if !host.registrar.conflicts.isEmpty && !host.registrar.isPaused {
                host.registrar.apply(s.prefs.shortcuts)
            }
        }
    }

    @ViewBuilder private var conflictBanner: some View {
        if conflicts.systemAppsGestureEnabled && conflicts.showDesktopGestureEnabled {
            Text(tr("Conflict detected: disable both \"Apps\" and \"Show Desktop\" in System Settings → Trackpad → More Gestures."))
                .font(.callout)
                .foregroundStyle(.orange)
        } else if conflicts.systemAppsGestureEnabled {
            Text(tr("Conflict detected: disable \"Apps\" in System Settings → Trackpad → More Gestures."))
                .font(.callout)
                .foregroundStyle(.orange)
        } else if conflicts.showDesktopGestureEnabled {
            Text(tr("Conflict detected: disable \"Show Desktop\" in System Settings → Trackpad → More Gestures."))
                .font(.callout)
                .foregroundStyle(.orange)
        } else {
            HStack(spacing: 6) {
                OVIAIcon(.done, size: 13)
                    .foregroundStyle(.green)
                Text(tr("No conflicting macOS trackpad gestures detected."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Native-style dual-pane vector preview inspired by System Settings → Trackpad → More Gestures.
/// Pure SwiftUI shapes: zero video bloat, crisp at Retina, adapts to dark/light & Reduce Motion.
private struct TrackpadGesturePreviewCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appearsActive) private var appearsActive

    private var isPaused: Bool {
        reduced || !appearsActive
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: isPaused)) { timeline in
            let progress = animationProgress(at: timeline.date.timeIntervalSinceReferenceDate)
            HStack(spacing: 12) {
                trackpadPane(progress: progress)
                desktopPane(progress: progress)
            }
            .frame(height: 112)
        }
    }

    /// Returns 0.0 (spread/closed) -> 1.0 (pinched/open) smoothly with natural pauses.
    private func animationProgress(at time: TimeInterval) -> CGFloat {
        if reduced { return 0.72 }
        let cycle = time.truncatingRemainder(dividingBy: 3.8)
        func smoothstep(_ t: Double) -> Double {
            let x = max(0, min(1, t))
            return x * x * (3 - 2 * x)
        }
        if cycle < 0.45 { return 0 }
        if cycle < 1.35 { return CGFloat(smoothstep((cycle - 0.45) / 0.90)) }
        if cycle < 2.35 { return 1 }
        if cycle < 3.25 { return CGFloat(1.0 - smoothstep((cycle - 2.35) / 0.90)) }
        return 0
    }

    private func trackpadPane(progress: CGFloat) -> some View {
        let isDark = colorScheme == .dark
        let wide: [CGPoint] = [
            CGPoint(x: 0.25, y: 0.72), // thumb
            CGPoint(x: 0.40, y: 0.28), // index
            CGPoint(x: 0.56, y: 0.22), // middle
            CGPoint(x: 0.73, y: 0.30)  // ring
        ]
        let tight: [CGPoint] = [
            CGPoint(x: 0.44, y: 0.58),
            CGPoint(x: 0.48, y: 0.46),
            CGPoint(x: 0.54, y: 0.44),
            CGPoint(x: 0.60, y: 0.48)
        ]
        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isDark ? 0.16 : 0.12), lineWidth: 1)
                    }
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                    .padding(7)

                ForEach(0..<4, id: \.self) { i in
                    let px = (wide[i].x + (tight[i].x - wide[i].x) * progress) * w
                    let py = (wide[i].y + (tight[i].y - wide[i].y) * progress) * h
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.20 + 0.14 * progress))
                            .frame(width: 22, height: 22)
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 11, height: 11)
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.2)
                            }
                    }
                    .position(x: px, y: py)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func desktopPane(progress: CGFloat) -> some View {
        let isDark = colorScheme == .dark
        let cardScale = 0.84 + 0.16 * progress
        let cardOpacity = Double(0.10 + 0.90 * progress)
        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: isDark
                                ? [Color.accentColor.opacity(0.28), Color.indigo.opacity(0.22), Color.black.opacity(0.42)]
                                : [Color.accentColor.opacity(0.26), Color.cyan.opacity(0.16), Color.primary.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isDark ? 0.16 : 0.12), lineWidth: 1)
                    }

                // Miniature menu bar
                HStack(spacing: 4) {
                    Capsule().fill(Color.white.opacity(isDark ? 0.25 : 0.55)).frame(width: 16, height: 3)
                    Spacer()
                    Circle().fill(Color.white.opacity(isDark ? 0.25 : 0.55)).frame(width: 3, height: 3)
                    Circle().fill(Color.white.opacity(isDark ? 0.25 : 0.55)).frame(width: 3, height: 3)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 7)

                // Emerging OVIA launcher glass window
                VStack(spacing: 6) {
                    Capsule()
                        .fill(Color.primary.opacity(isDark ? 0.28 : 0.16))
                        .frame(width: 44, height: 6)
                    VStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { row in
                            HStack(spacing: 6) {
                                ForEach(0..<5, id: \.self) { col in
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.45 + 0.1 * Double((row + col) % 4)))
                                        .frame(width: 9, height: 9)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isDark ? Color.black.opacity(0.42) : Color.white.opacity(0.76))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(isDark ? 0.22 : 0.65), lineWidth: 0.8)
                        }
                }
                .scaleEffect(cardScale)
                .opacity(cardOpacity)
                .offset(y: -4 + 2 * (1 - progress))

                // Miniature Dock
                HStack(spacing: 4) {
                    ForEach(0..<6, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                            .fill(i == 1 ? Color.accentColor : Color.white.opacity(isDark ? 0.45 : 0.82))
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background {
                    Capsule()
                        .fill(isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.46))
                }
                .frame(width: w, height: h, alignment: .bottom)
                .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity)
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
                    .init(tr("Import preset"), icon: .importFile, disabled: s.editing) { host.importPreset() },
                    .init(tr("Export preset"), icon: .exportFile, disabled: s.editing) { host.exportPreset() }
                ])
                LabeledContent(tr("Restore a snapshot")) {
                    HStack(spacing: 8) {
                        SnapshotMenu(
                            title: tr("Select snapshot"),
                            items: s.history.map { file in
                                (snapshotLabel(file), { host.restore(file) })
                            }
                        )
                        .disabled(s.editing || s.history.isEmpty)
                        Button(tr("Clear")) { host.clearHistory() }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                            .disabled(s.editing || s.history.isEmpty)
                    }
                }
            }
            Section(tr("App folders")) {
                ForEach(s.prefs.roots, id: \.self) { url in
                    HStack {
                        Text(url.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            s.state.preferences.roots.removeAll { $0 == url }
                            s.index.start(roots: s.prefs.roots, customApps: s.prefs.customApps)
                        } label: {
                            OVIAIcon(.delete).accessibilityLabel(tr("Stop scanning this folder"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                SettingsActionGrid(preferredColumns: 3, fallbackColumns: 2, items: SettingsView.appFoldersActionItems(s: s, host: host, cacheCleared: cacheCleared) {
                    s.index.clearCache()
                    cacheCleared = true
                    resetCacheTask?.cancel()
                    resetCacheTask = Task {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        cacheCleared = false
                    }
                })
            }
            Section {
                SettingsActionGrid(preferredColumns: 2, fallbackColumns: 2, items: [
                    .init(tr("Restore default preferences")) {
                        guard host.confirm(tr("Reset preferences and shortcuts? Layouts, app folders and login items are kept."), confirmTitle: tr("Restore Defaults")) else { return }
                        var defaults = Preferences()
                        defaults.roots = s.prefs.roots
                        defaults.customApps = s.prefs.customApps
                        setLanguage(defaults.language)
                        s.state.preferences = defaults
                    },
                    .init(tr("Restore factory settings")) { host.factoryReset() }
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
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        ScrollView {
            VStack(spacing: 12) {
                if let icon = Brand.appIcon(points: 112, scale: displayScale) {
                    Image(decorative: icon, scale: displayScale)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .frame(width: 112, height: 112)
                } else {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .frame(width: 112, height: 112)
                }
                OVIAWordmarkView()
                    .frame(width: 168, height: 64)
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
    let fixedWidth: CGFloat?
    let action: () -> Void

    init(_ title: String, icon: OVIAIcon.Glyph? = nil, role: ButtonRole? = nil, fullWidth: Bool = true, fixedWidth: CGFloat? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.role = role
        self.fullWidth = fullWidth
        self.fixedWidth = fixedWidth
        self.action = action
    }

    static func requiredGridWidth(items: [SettingsActionItem], columns: Int, spacing: CGFloat = 10) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = items.map { item -> CGFloat in
            let textW = ceil((item.title as NSString).size(withAttributes: [.font: font]).width)
            return textW + (item.icon != nil ? 21 : 0) + 26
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
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: (fullWidth || fixedWidth != nil) ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .frame(width: fixedWidth)
        .accessibilityLabel(title)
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
