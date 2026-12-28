import SwiftUI
import Carbon
import ServiceManagement

struct Shortcut: Codable, Equatable {
    var key = "O"
    var modifiers = UInt32(controlKey | optionKey)

    // Physical key positions use Apple's ANSI key constants.
    static let keys: [(String, Int)] = [
        ("A", kVK_ANSI_A), ("B", kVK_ANSI_B), ("C", kVK_ANSI_C), ("D", kVK_ANSI_D),
        ("E", kVK_ANSI_E), ("F", kVK_ANSI_F), ("G", kVK_ANSI_G), ("H", kVK_ANSI_H),
        ("I", kVK_ANSI_I), ("J", kVK_ANSI_J), ("K", kVK_ANSI_K), ("L", kVK_ANSI_L),
        ("M", kVK_ANSI_M), ("N", kVK_ANSI_N), ("O", kVK_ANSI_O), ("P", kVK_ANSI_P),
        ("Q", kVK_ANSI_Q), ("R", kVK_ANSI_R), ("S", kVK_ANSI_S), ("T", kVK_ANSI_T),
        ("U", kVK_ANSI_U), ("V", kVK_ANSI_V), ("W", kVK_ANSI_W), ("X", kVK_ANSI_X),
        ("Y", kVK_ANSI_Y), ("Z", kVK_ANSI_Z),
        ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3),
        ("4", kVK_ANSI_4), ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7),
        ("8", kVK_ANSI_8), ("9", kVK_ANSI_9), ("␣", kVK_Space),
        ("F1", kVK_F1), ("F2", kVK_F2), ("F3", kVK_F3), ("F4", kVK_F4),
        ("F5", kVK_F5), ("F6", kVK_F6), ("F7", kVK_F7), ("F8", kVK_F8),
        ("F9", kVK_F9), ("F10", kVK_F10), ("F11", kVK_F11), ("F12", kVK_F12)
    ]
    static let combinations: [(String, Int)] = [
        ("⌃⌥", controlKey | optionKey), ("⌃⇧", controlKey | shiftKey),
        ("⌥⌘", optionKey | cmdKey), ("⌃⌘", controlKey | cmdKey),
        ("⌃⌥⇧", controlKey | optionKey | shiftKey), ("⌃⇧⌘", controlKey | shiftKey | cmdKey),
        ("⌥⇧⌘", optionKey | shiftKey | cmdKey), ("⌃⌥⌘", controlKey | optionKey | cmdKey),
        ("⌃⌥⇧⌘", controlKey | optionKey | shiftKey | cmdKey)
    ]

    var label: String { (Self.combinations.first { $0.1 == modifiers }?.0 ?? "") + key }

    var code: UInt32? {
        guard Self.combinations.contains(where: { $0.1 == modifiers }),
              !["⌃⌘F", "⌃⌘Q", "⌥⌘H", "⌥⌘W", "⌥⌘D", "⌥⌘M", "⌃⌥␣"].contains(label),
              let pair = Self.keys.first(where: { $0.0 == key }) else { return nil }
        return UInt32(pair.1)
    }
}

@MainActor
final class ShortcutRegistrar: ObservableObject {
    var fire: ((String) -> Void)?
    @Published private(set) var conflicts: Set<String> = []
    private var registered: [String: (shortcut: Shortcut, token: UInt32, ref: EventHotKeyRef)] = [:]
    private var handler: EventHandlerRef?
    private var token: UInt32 = 0

    deinit {
        for item in registered.values { UnregisterEventHotKey(item.ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    func apply(_ shortcuts: [String: Shortcut]) {
        for (target, item) in registered where item.shortcut != shortcuts[target] {
            UnregisterEventHotKey(item.ref)
            registered.removeValue(forKey: target)
        }
        var failed = Set<String>()
        for target in shortcuts.keys.sorted() {
            if let value = shortcuts[target], !assign(value, to: target) { failed.insert(target) }
        }
        if conflicts != failed { conflicts = failed }
    }

    /// Keep the previous binding alive until the system accepts its replacement.
    fileprivate func assign(_ shortcut: Shortcut, to target: String) -> Bool {
        if registered[target]?.shortcut == shortcut { return true }
        guard let code = shortcut.code, !reserved(code, shortcut.modifiers) else { return false }
        if handler == nil { installHandler() }
        guard handler != nil else { return false }
        token &+= 1
        let id = EventHotKeyID(signature: 0x4F564941, id: token) // OVIA
        var ref: EventHotKeyRef?
        guard RegisterEventHotKey(code, shortcut.modifiers, id, GetApplicationEventTarget(),
                                  UInt32(kEventHotKeyExclusive), &ref) == noErr, let ref else { return false }
        if let old = registered[target] { UnregisterEventHotKey(old.ref) }
        registered[target] = (shortcut, token, ref)
        if conflicts.contains(target) { conflicts.remove(target) }
        return true
    }

    private func reserved(_ code: UInt32, _ modifiers: UInt32) -> Bool {
        var keys: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&keys) == noErr,
              let records = keys?.takeRetainedValue() as? [[String: Any]] else { return true }
        return records.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true &&
            $0[kHISymbolicHotKeyCode as String] as? UInt32 == code &&
            $0[kHISymbolicHotKeyModifiers as String] as? UInt32 == modifiers
        }
    }

    private func installHandler() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                  eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var received = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &received) == noErr,
                  received.signature == 0x4F564941 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<ShortcutRegistrar>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated {
                if let target = owner.registered.first(where: { $0.value.token == received.id })?.key {
                    owner.fire?(target)
                }
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}

struct ShortcutSettings: View {
    @Binding var shortcuts: [String: Shortcut]
    let targets: [(String, String)]
    @ObservedObject var registrar: ShortcutRegistrar
    var buttonWidth: CGFloat? = nil

    @State private var editing: String?
    @State private var draft = Shortcut()
    @State private var rejected = false

    var body: some View {
        ForEach(targets, id: \.0) { id, title in
            LabeledContent(title) {
                HStack(spacing: 8) {
                    if registrar.conflicts.contains(id) {
                        Text(tr("Shortcut unavailable")).foregroundStyle(.red)
                    }
                    if shortcuts[id] != nil {
                        Button {
                            shortcuts[id] = nil
                            registrar.apply(shortcuts)
                        } label: {
                            OVIAIcon(.cancel).accessibilityLabel(tr("Remove shortcut"))
                        }
                        .buttonStyle(.plain)
                    }
                    SettingsAction(shortcuts[id]?.label ?? tr("Set shortcut"), fullWidth: buttonWidth != nil, fixedWidth: buttonWidth) {
                        draft = shortcuts[id] ?? Shortcut()
                        rejected = false
                        editing = id
                    }
                    .popover(isPresented: Binding(get: { editing == id }, set: { if !$0 { editing = nil } })) {
                        editor(for: id)
                    }
                }
            }
        }
    }

    private func editor(for id: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(tr("Modifiers"), selection: $draft.modifiers) {
                    ForEach(Shortcut.combinations, id: \.1) { label, flags in
                        Text(label).tag(UInt32(flags))
                    }
                }
                Picker(tr("Key"), selection: $draft.key) {
                    ForEach(Shortcut.keys, id: \.0) { key, _ in Text(key).tag(key) }
                }
            }
            if rejected {
                Text(tr("This shortcut is reserved or already in use.")).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button { editing = nil } label: { Text(tr("Cancel")).frame(minWidth: 72) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard !shortcuts.contains(where: { $0.key != id && $0.value == draft }),
                          registrar.assign(draft, to: id) else { rejected = true; return }
                    shortcuts[id] = draft
                    editing = nil
                } label: { Text(tr("Save")).frame(minWidth: 72) }
                .keyboardShortcut(.defaultAction)
            }
        }
        .onChange(of: draft) { rejected = false }
        .padding().frame(width: 340)
    }
}

struct LoginSwitch: View {
    @State private var status = SMAppService.mainApp.status
    @State private var failed = false
    private var installed: Bool {
        let url = Bundle.main.bundleURL.standardizedFileURL
        return FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
            .contains { url.path.hasPrefix($0.path + "/") }
    }

    /// Read synchronously during applicationDidFinishLaunching.
    static var launchedAtLogin: Bool {
        isLoginEvent(NSAppleEventManager.shared().currentAppleEvent)
    }

    static func isLoginEvent(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    var body: some View {
        Toggle(tr("Open at login"), isOn: Binding(
            get: { status == .enabled || status == .requiresApproval },
            set: update
        ))
        .onAppear { status = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
        if status == .requiresApproval {
            HStack {
                Text(tr("Login item requires approval in System Settings."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("Approve in Login Items")) {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        } else if failed {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr(installed
                    ? "Could not register login item. Local ad-hoc signed builds may be restricted by macOS."
                    : "Move OVIA to Applications and reopen it there to enable Open at login."))
                    .font(.callout)
                    .foregroundStyle(.red)
                Button(tr("Open Login Items")) {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
    }

    private func update(_ enabled: Bool) {
        let service = SMAppService.mainApp
        failed = false
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            if enabled { failed = true }
        }
        status = service.status
    }
}
