import AppKit
import Carbon
import ServiceManagement
import SwiftUI

enum DoubleTapModifier: String, Codable, CaseIterable, Equatable, Hashable {
    case option
    case command
    case control
    case shift

    var symbol: String {
        switch self {
        case .option: return "⌥"
        case .command: return "⌘"
        case .control: return "⌃"
        case .shift: return "⇧"
        }
    }

    var localizedLabel: String {
        String(format: tr("Double-Tap %@"), symbol)
    }
}

enum ShortcutValidation: Equatable {
    case valid
    case requiresModifier
    case reservedBySystem
    case unknownKey
}

/// Pure, deterministic state machine detecting two clean, isolated taps of the same modifier key.
/// - Single press duration must be <= 0.28s (long-presses are rejected).
/// - Interval between first release and second press must be <= 0.32s.
/// - Any intervening other modifier, ordinary key press, or mouse click aborts immediately.
struct DoubleTapModifierDetector {
    static let maxPressDuration: TimeInterval = 0.28
    static let maxTapInterval: TimeInterval = 0.32
    private static let epsilon: TimeInterval = 1e-6
    private static let trackedMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    private enum Phase: Equatable {
        case idle
        case firstDown(DoubleTapModifier, TimeInterval)
        case awaitingSecondDown(DoubleTapModifier, firstUp: TimeInterval)
        case secondDown(DoubleTapModifier, TimeInterval)
        case contaminated
    }

    private var phase: Phase = .idle

    mutating func reset() {
        phase = .idle
    }

    /// Aborts any in-progress double-tap when a non-modifier key or mouse click occurs.
    /// If a modifier is still physically held during the event (e.g. ⌘+C or ⌥+Click),
    /// stays `.contaminated` until all modifiers return to neutral.
    mutating func cancelForActivity(activeModifiers: NSEvent.ModifierFlags = []) {
        let clean = activeModifiers.intersection(Self.trackedMask)
        phase = clean.isEmpty ? .idle : .contaminated
    }

    private static func singleModifier(from flags: NSEvent.ModifierFlags) -> (mod: DoubleTapModifier?, count: Int) {
        let clean = flags.intersection(trackedMask)
        var found: DoubleTapModifier?
        var count = 0
        if clean.contains(.option)  { found = .option;  count += 1 }
        if clean.contains(.command) { found = .command; count += 1 }
        if clean.contains(.control) { found = .control; count += 1 }
        if clean.contains(.shift)   { found = .shift;   count += 1 }
        return (count == 1 ? found : nil, count)
    }

    mutating func processFlagsChanged(
        _ flags: NSEvent.ModifierFlags,
        keyCode: UInt16? = nil,
        timestamp: TimeInterval
    ) -> DoubleTapModifier? {
        let clean = flags.intersection(Self.trackedMask)

        // Caps Lock (57) or Fn/Globe (63) activity counts as pressing another key and aborts immediately.
        if keyCode == UInt16(kVK_CapsLock) || keyCode == UInt16(kVK_Function) || flags.contains(.function) {
            phase = clean.isEmpty ? .idle : .contaminated
            return nil
        }

        let (single, count) = Self.singleModifier(from: clean)
        if count > 1 {
            phase = .contaminated
            return nil
        }

        switch phase {
        case .contaminated:
            if count == 0 {
                phase = .idle
            }
            return nil

        case .idle:
            if let mod = single {
                phase = .firstDown(mod, timestamp)
            }
            return nil

        case .firstDown(let expected, let downTime):
            if count == 0 {
                let duration = timestamp - downTime
                if duration >= 0 && duration <= Self.maxPressDuration + Self.epsilon {
                    phase = .awaitingSecondDown(expected, firstUp: timestamp)
                } else {
                    phase = .idle
                }
            } else if single != expected {
                phase = .contaminated
            }
            return nil

        case .awaitingSecondDown(let expected, let firstUp):
            guard let mod = single else { return nil }
            if mod == expected {
                let interval = timestamp - firstUp
                if interval >= 0 && interval <= Self.maxTapInterval + Self.epsilon {
                    phase = .secondDown(expected, timestamp)
                } else {
                    phase = .firstDown(mod, timestamp)
                }
            } else {
                phase = .firstDown(mod, timestamp)
            }
            return nil

        case .secondDown(let expected, let downTime):
            if count == 0 {
                let duration = timestamp - downTime
                phase = .idle
                if duration >= 0 && duration <= Self.maxPressDuration + Self.epsilon {
                    return expected
                }
                return nil
            } else if single != expected {
                phase = .contaminated
            }
            return nil
        }
    }
}

struct Shortcut: Codable, Equatable, Hashable {
    enum KeyKind: Equatable {
        case alphanumeric
        case symbol
        case specialSafe
        case function
    }

    struct KeyDescriptor: Equatable {
        let name: String
        let code: Int
        let kind: KeyKind
    }

    var key: String
    var modifiers: UInt32
    var doubleTap: DoubleTapModifier?

    static let validModifierMask = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    static let optionSpace = Shortcut(key: "Space", modifiers: UInt32(optionKey))
    static let controlSpace = Shortcut(key: "Space", modifiers: UInt32(controlKey))
    static let commandSpace = Shortcut(key: "Space", modifiers: UInt32(cmdKey))
    static let bareF4 = Shortcut(key: "F4", modifiers: 0)

    static func doubleTap(_ modifier: DoubleTapModifier) -> Shortcut {
        Shortcut(key: "", modifiers: 0, doubleTap: modifier)
    }

    init(key: String = "O", modifiers: UInt32 = UInt32(controlKey | optionKey), doubleTap: DoubleTapModifier? = nil) {
        if let doubleTap {
            self.doubleTap = doubleTap
            self.key = ""
            self.modifiers = 0
        } else {
            self.doubleTap = nil
            self.key = Self.canonicalKey(key)
            self.modifiers = modifiers
        }
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case modifiers
        case doubleTap
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let dt = try c.decodeIfPresent(DoubleTapModifier.self, forKey: .doubleTap) {
            self.doubleTap = dt
            self.key = ""
            self.modifiers = 0
        } else {
            self.doubleTap = nil
            let rawKey = try c.decodeIfPresent(String.self, forKey: .key) ?? "O"
            self.key = Self.canonicalKey(rawKey)
            self.modifiers = try c.decodeIfPresent(UInt32.self, forKey: .modifiers) ?? UInt32(controlKey | optionKey)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let doubleTap {
            try c.encode(doubleTap, forKey: .doubleTap)
        } else {
            try c.encode(key, forKey: .key)
            try c.encode(modifiers, forKey: .modifiers)
        }
    }

    /// Normalizes legacy Build 8 `"␣"` and whitespace representations to `"Space"` while preserving case.
    static func canonicalKey(_ raw: String) -> String {
        switch raw {
        case "␣", " ", "SPACE", "space":
            return "Space"
        case "TAB", "tab", "⇥":
            return "Tab"
        case "RETURN", "return", "Enter", "ENTER", "↩":
            return "Return"
        default:
            if raw.count == 1 {
                return raw.uppercased()
            }
            if (raw.hasPrefix("f") || raw.hasPrefix("F")),
               let num = Int(raw.dropFirst()), (1...19).contains(num) {
                return "F\(num)"
            }
            return raw
        }
    }

    // Physical key positions use Apple's ANSI virtual key constants.
    static let descriptors: [KeyDescriptor] = [
        // Letters A–Z
        .init(name: "A", code: kVK_ANSI_A, kind: .alphanumeric),
        .init(name: "B", code: kVK_ANSI_B, kind: .alphanumeric),
        .init(name: "C", code: kVK_ANSI_C, kind: .alphanumeric),
        .init(name: "D", code: kVK_ANSI_D, kind: .alphanumeric),
        .init(name: "E", code: kVK_ANSI_E, kind: .alphanumeric),
        .init(name: "F", code: kVK_ANSI_F, kind: .alphanumeric),
        .init(name: "G", code: kVK_ANSI_G, kind: .alphanumeric),
        .init(name: "H", code: kVK_ANSI_H, kind: .alphanumeric),
        .init(name: "I", code: kVK_ANSI_I, kind: .alphanumeric),
        .init(name: "J", code: kVK_ANSI_J, kind: .alphanumeric),
        .init(name: "K", code: kVK_ANSI_K, kind: .alphanumeric),
        .init(name: "L", code: kVK_ANSI_L, kind: .alphanumeric),
        .init(name: "M", code: kVK_ANSI_M, kind: .alphanumeric),
        .init(name: "N", code: kVK_ANSI_N, kind: .alphanumeric),
        .init(name: "O", code: kVK_ANSI_O, kind: .alphanumeric),
        .init(name: "P", code: kVK_ANSI_P, kind: .alphanumeric),
        .init(name: "Q", code: kVK_ANSI_Q, kind: .alphanumeric),
        .init(name: "R", code: kVK_ANSI_R, kind: .alphanumeric),
        .init(name: "S", code: kVK_ANSI_S, kind: .alphanumeric),
        .init(name: "T", code: kVK_ANSI_T, kind: .alphanumeric),
        .init(name: "U", code: kVK_ANSI_U, kind: .alphanumeric),
        .init(name: "V", code: kVK_ANSI_V, kind: .alphanumeric),
        .init(name: "W", code: kVK_ANSI_W, kind: .alphanumeric),
        .init(name: "X", code: kVK_ANSI_X, kind: .alphanumeric),
        .init(name: "Y", code: kVK_ANSI_Y, kind: .alphanumeric),
        .init(name: "Z", code: kVK_ANSI_Z, kind: .alphanumeric),
        // Digits 0–9
        .init(name: "0", code: kVK_ANSI_0, kind: .alphanumeric),
        .init(name: "1", code: kVK_ANSI_1, kind: .alphanumeric),
        .init(name: "2", code: kVK_ANSI_2, kind: .alphanumeric),
        .init(name: "3", code: kVK_ANSI_3, kind: .alphanumeric),
        .init(name: "4", code: kVK_ANSI_4, kind: .alphanumeric),
        .init(name: "5", code: kVK_ANSI_5, kind: .alphanumeric),
        .init(name: "6", code: kVK_ANSI_6, kind: .alphanumeric),
        .init(name: "7", code: kVK_ANSI_7, kind: .alphanumeric),
        .init(name: "8", code: kVK_ANSI_8, kind: .alphanumeric),
        .init(name: "9", code: kVK_ANSI_9, kind: .alphanumeric),
        // ANSI Punctuation / Symbols (valid with ⌃, ⌘, or 2–4 modifiers; blocked bare or with single ⌥/⇧)
        .init(name: "`", code: kVK_ANSI_Grave, kind: .symbol),
        .init(name: "-", code: kVK_ANSI_Minus, kind: .symbol),
        .init(name: "=", code: kVK_ANSI_Equal, kind: .symbol),
        .init(name: "[", code: kVK_ANSI_LeftBracket, kind: .symbol),
        .init(name: "]", code: kVK_ANSI_RightBracket, kind: .symbol),
        .init(name: "\\", code: kVK_ANSI_Backslash, kind: .symbol),
        .init(name: ";", code: kVK_ANSI_Semicolon, kind: .symbol),
        .init(name: "'", code: kVK_ANSI_Quote, kind: .symbol),
        .init(name: ",", code: kVK_ANSI_Comma, kind: .symbol),
        .init(name: ".", code: kVK_ANSI_Period, kind: .symbol),
        .init(name: "/", code: kVK_ANSI_Slash, kind: .symbol),
        // Safe non-character navigation & action keys
        .init(name: "Space", code: kVK_Space, kind: .specialSafe),
        .init(name: "Tab", code: kVK_Tab, kind: .specialSafe),
        .init(name: "Return", code: kVK_Return, kind: .specialSafe),
        .init(name: "←", code: kVK_LeftArrow, kind: .specialSafe),
        .init(name: "→", code: kVK_RightArrow, kind: .specialSafe),
        .init(name: "↑", code: kVK_UpArrow, kind: .specialSafe),
        .init(name: "↓", code: kVK_DownArrow, kind: .specialSafe),
        // Function keys F1–F19
        .init(name: "F1", code: kVK_F1, kind: .function),
        .init(name: "F2", code: kVK_F2, kind: .function),
        .init(name: "F3", code: kVK_F3, kind: .function),
        .init(name: "F4", code: kVK_F4, kind: .function),
        .init(name: "F5", code: kVK_F5, kind: .function),
        .init(name: "F6", code: kVK_F6, kind: .function),
        .init(name: "F7", code: kVK_F7, kind: .function),
        .init(name: "F8", code: kVK_F8, kind: .function),
        .init(name: "F9", code: kVK_F9, kind: .function),
        .init(name: "F10", code: kVK_F10, kind: .function),
        .init(name: "F11", code: kVK_F11, kind: .function),
        .init(name: "F12", code: kVK_F12, kind: .function),
        .init(name: "F13", code: kVK_F13, kind: .function),
        .init(name: "F14", code: kVK_F14, kind: .function),
        .init(name: "F15", code: kVK_F15, kind: .function),
        .init(name: "F16", code: kVK_F16, kind: .function),
        .init(name: "F17", code: kVK_F17, kind: .function),
        .init(name: "F18", code: kVK_F18, kind: .function),
        .init(name: "F19", code: kVK_F19, kind: .function)
    ]

    private static let descriptorByName: [String: KeyDescriptor] = {
        Dictionary(uniqueKeysWithValues: descriptors.map { ($0.name, $0) })
    }()

    private static let descriptorByCode: [Int: KeyDescriptor] = {
        var map = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.code, $0) })
        // Map keypad Enter to Return so full-size keyboards record cleanly.
        if let ret = map[kVK_Return] {
            map[kVK_ANSI_KeypadEnter] = ret
        }
        return map
    }()

    static let functionKeyCodes: Set<UInt32> = {
        Set(descriptors.filter { $0.kind == .function }.map { UInt32($0.code) })
    }()

    /// Hard-reserved macOS session/window shortcuts that should never be hijacked.
    private static let systemReservedLabels: Set<String> = [
        "⌃⌘F", "⌃⌘Q", "⌥⌘H", "⌥⌘W", "⌥⌘D", "⌥⌘M"
    ]

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let clean = flags.intersection([.control, .option, .shift, .command])
        var mask: UInt32 = 0
        if clean.contains(.control) { mask |= UInt32(controlKey) }
        if clean.contains(.option)  { mask |= UInt32(optionKey) }
        if clean.contains(.shift)   { mask |= UInt32(shiftKey) }
        if clean.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    static func modifierSymbols(for mask: UInt32) -> [String] {
        var out: [String] = []
        if (mask & UInt32(controlKey)) != 0 { out.append("⌃") }
        if (mask & UInt32(optionKey))  != 0 { out.append("⌥") }
        if (mask & UInt32(shiftKey))   != 0 { out.append("⇧") }
        if (mask & UInt32(cmdKey))     != 0 { out.append("⌘") }
        return out
    }

    static func localizedKeyName(_ canonical: String) -> String {
        switch canonical {
        case "Space": return tr("Space")
        case "Return": return tr("Return")
        case "Tab": return tr("Tab")
        default: return canonical
        }
    }

    static func fromKeyEvent(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> (shortcut: Shortcut?, validation: ShortcutValidation) {
        let mods = carbonModifiers(from: modifierFlags)
        guard let desc = descriptorByCode[Int(keyCode)] else {
            return (nil, .unknownKey)
        }
        let candidate = Shortcut(key: desc.name, modifiers: mods)
        let status = candidate.validation
        return (status == .valid ? candidate : nil, status)
    }

    /// Checks whether another OVIA shortcut slot already uses the exact same trigger.
    static func conflictingTarget(for candidate: Shortcut, excluding targetID: String, in shortcuts: [String: Shortcut]) -> String? {
        shortcuts.first(where: { $0.key != targetID && $0.value == candidate })?.key
    }

    var canonicalLabel: String {
        if let doubleTap {
            return "DoubleTap:\(doubleTap.rawValue)"
        }
        return Self.modifierSymbols(for: modifiers).joined() + key
    }

    var label: String {
        if let doubleTap {
            return doubleTap.localizedLabel
        }
        let mods = Self.modifierSymbols(for: modifiers).joined()
        let keyTitle = Self.localizedKeyName(key)
        if mods.isEmpty {
            return keyTitle
        }
        if key.count > 1 {
            return "\(mods) + \(keyTitle)"
        }
        return mods + keyTitle
    }

    var keycapTokens: [String] {
        if let doubleTap {
            return [doubleTap.symbol, doubleTap.symbol]
        }
        var tokens = Self.modifierSymbols(for: modifiers)
        if !key.isEmpty {
            tokens.append(Self.localizedKeyName(key))
        }
        return tokens
    }

    var validation: ShortcutValidation {
        if doubleTap != nil {
            return .valid
        }
        guard (modifiers & ~Self.validModifierMask) == 0,
              let desc = Self.descriptorByName[Self.canonicalKey(key)] else {
            return .unknownKey
        }
        if Self.systemReservedLabels.contains(canonicalLabel) {
            return .reservedBySystem
        }
        let modCount = Self.modifierSymbols(for: modifiers).count
        switch modCount {
        case 0:
            // B. Bare function keys F1–F19 are allowed without modifiers; all other bare keys are blocked.
            return desc.kind == .function ? .valid : .requiresModifier

        case 1:
            // A. Single modifier + safe key:
            // - Function keys F1–F19 work with any single modifier (⌥, ⌃, ⌘, ⇧).
            // - Space, Tab, Return, Arrows work with single ⌥, ⌃, or ⌘ (single ⇧ blocked to protect typing/selection).
            // - Letters/digits/symbols work with single ⌃ or ⌘; bare ⌥+char and bare ⇧+char are strictly blocked.
            switch desc.kind {
            case .function:
                return .valid
            case .specialSafe:
                let allowed = modifiers == UInt32(optionKey) || modifiers == UInt32(controlKey) || modifiers == UInt32(cmdKey)
                return allowed ? .valid : .requiresModifier
            case .alphanumeric, .symbol:
                let allowed = modifiers == UInt32(controlKey) || modifiers == UInt32(cmdKey)
                return allowed ? .valid : .requiresModifier
            }

        default:
            // C. All 2–4 modifier combinations (⌃⌥, ⌃⇧, ⌥⌘, ⌃⌘, ⌥⇧, ⇧⌘, ⌃⌥⇧, ⌃⇧⌘, ⌥⇧⌘, ⌃⌥⌘, ⌃⌥⇧⌘) + any supported key.
            return .valid
        }
    }

    var isValid: Bool {
        validation == .valid
    }

    var code: UInt32? {
        guard doubleTap == nil,
              validation == .valid,
              let desc = Self.descriptorByName[Self.canonicalKey(key)] else {
            return nil
        }
        return UInt32(desc.code)
    }
}

@MainActor
final class ShortcutRegistrar: ObservableObject {
    var fire: ((String) -> Void)?
    @Published private(set) var conflicts: Set<String> = []
    @Published private(set) var isPaused = false

    private var desiredShortcuts: [String: Shortcut] = [:]
    private var pauseTokens = Set<UUID>()
    private var registered: [String: (shortcut: Shortcut, token: UInt32, ref: EventHotKeyRef)] = [:]
    private var doubleTapTargets: [DoubleTapModifier: String] = [:]
    private var doubleTapDetector = DoubleTapModifierDetector()
    private var handler: EventHandlerRef?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var token: UInt32 = 0

    deinit {
        for item in registered.values { UnregisterEventHotKey(item.ref) }
        if let handler { RemoveEventHandler(handler) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    /// Temporarily suspends all global hotkeys and double-tap modifier monitors while recording
    /// a shortcut so pressing an active trigger never accidentally toggles OVIA mid-recording.
    /// Uses reference-counted tokens so switching popovers across rows never prematurely resumes.
    func beginPause(_ id: UUID) {
        let wasEmpty = pauseTokens.isEmpty
        pauseTokens.insert(id)
        guard wasEmpty else { return }
        isPaused = true
        unregisterAllActiveHotKeys()
        doubleTapTargets.removeAll()
        updateDoubleTapMonitors()
    }

    func endPause(_ id: UUID) {
        guard pauseTokens.remove(id) != nil, pauseTokens.isEmpty else { return }
        isPaused = false
        syncActiveBindings()
    }

    func resumeAll() {
        let hadPause = !pauseTokens.isEmpty || isPaused
        pauseTokens.removeAll()
        guard hadPause else { return }
        isPaused = false
        syncActiveBindings()
    }

    func apply(_ shortcuts: [String: Shortcut]) {
        desiredShortcuts = shortcuts
        if !isPaused {
            syncActiveBindings()
        }
    }

    func isSystemOccupied(_ shortcut: Shortcut) -> Bool {
        guard shortcut.doubleTap == nil, let code = shortcut.code else { return false }
        return reserved(code, shortcut.modifiers)
    }

    private func unregisterAllActiveHotKeys() {
        for item in registered.values {
            UnregisterEventHotKey(item.ref)
        }
        registered.removeAll()
    }

    private func syncActiveBindings() {
        for (target, item) in registered {
            if let next = desiredShortcuts[target], next.doubleTap == nil, item.shortcut == next {
                continue
            }
            UnregisterEventHotKey(item.ref)
            registered.removeValue(forKey: target)
        }

        var nextDoubleTaps: [DoubleTapModifier: String] = [:]
        var failed = Set<String>()

        for target in desiredShortcuts.keys.sorted() {
            guard let value = desiredShortcuts[target] else { continue }
            if let dt = value.doubleTap {
                if nextDoubleTaps[dt] == nil {
                    nextDoubleTaps[dt] = target
                } else {
                    failed.insert(target)
                }
            } else if !assignCarbonHotKey(value, to: target) {
                failed.insert(target)
            }
        }

        doubleTapTargets = nextDoubleTaps
        updateDoubleTapMonitors()
        if conflicts != failed {
            conflicts = failed
        }
    }

    /// Keeps the previous Carbon binding alive until macOS accepts its replacement.
    private func assignCarbonHotKey(_ shortcut: Shortcut, to target: String) -> Bool {
        if registered[target]?.shortcut == shortcut { return true }
        guard let code = shortcut.code, !reserved(code, shortcut.modifiers) else { return false }
        if handler == nil { installHandler() }
        guard handler != nil else { return false }
        token &+= 1
        let id = EventHotKeyID(signature: 0x4F564941, id: token) // OVIA
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, shortcut.modifiers, id, GetApplicationEventTarget(),
                                         UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else { return false }
        if let old = registered[target] { UnregisterEventHotKey(old.ref) }
        registered[target] = (shortcut, token, ref)
        return true
    }

    private func reserved(_ code: UInt32, _ modifiers: UInt32) -> Bool {
        var keys: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&keys) == noErr,
              let records = keys?.takeRetainedValue() as? [[String: Any]] else {
            return false
        }
        let isFnKey = Shortcut.functionKeyCodes.contains(code)
        let fnHardwareBit: UInt32 = 0x20000
        return records.contains { record in
            guard (record[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue == true,
                  let recCode = (record[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value,
                  recCode == code,
                  let recMods = (record[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value else {
                return false
            }
            let normalizedRecMods = isFnKey ? (recMods & ~fnHardwareBit) : recMods
            return normalizedRecMods == modifiers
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
                guard !owner.isPaused else { return noErr }
                if let target = owner.registered.first(where: { $0.value.token == received.id })?.key {
                    owner.fire?(target)
                }
                return noErr
            }
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func updateDoubleTapMonitors() {
        let shouldMonitor = !isPaused && !doubleTapTargets.isEmpty
        if shouldMonitor {
            guard globalMonitor == nil, localMonitor == nil else { return }
            doubleTapDetector.reset()
            let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.handleMonitorEvent(event)
                }
            }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                self?.handleMonitorEvent(event)
                return event
            }
        } else {
            if let globalMonitor {
                NSEvent.removeMonitor(globalMonitor)
                self.globalMonitor = nil
            }
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
                self.localMonitor = nil
            }
            doubleTapDetector.reset()
        }
    }

    private func handleMonitorEvent(_ event: NSEvent) {
        guard !isPaused, !doubleTapTargets.isEmpty else { return }
        switch event.type {
        case .flagsChanged:
            if let hit = doubleTapDetector.processFlagsChanged(event.modifierFlags,
                                                               keyCode: event.keyCode,
                                                               timestamp: event.timestamp),
               let target = doubleTapTargets[hit] {
                fire?(target)
            }
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown:
            doubleTapDetector.cancelForActivity(activeModifiers: event.modifierFlags)
        default:
            break
        }
    }
}

struct ShortcutSettings: View {
    @Binding var shortcuts: [String: Shortcut]
    let targets: [(String, String)]
    @ObservedObject var registrar: ShortcutRegistrar
    var buttonWidth: CGFloat? = nil

    @State private var editing: String?

    var body: some View {
        ForEach(targets, id: \.0) { id, title in
            LabeledContent {
                HStack(spacing: 8) {
                    if shortcuts[id] != nil {
                        Button {
                            shortcuts[id] = nil
                            registrar.apply(shortcuts)
                        } label: {
                            OVIAIcon(.cancel).accessibilityLabel(tr("Remove shortcut"))
                        }
                        .buttonStyle(.plain)
                    }
                    SettingsAction(shortcuts[id]?.label ?? tr("Set shortcut"),
                                   fullWidth: buttonWidth != nil,
                                   fixedWidth: buttonWidth) {
                        editing = id
                    }
                    .popover(isPresented: Binding(
                        get: { editing == id },
                        set: { isOpen in
                            if !isOpen && editing == id {
                                editing = nil
                            }
                        }
                    )) {
                        ShortcutRecorderPopover(
                            targetID: id,
                            targetTitle: title,
                            initialShortcut: shortcuts[id],
                            allShortcuts: shortcuts,
                            allTargets: targets,
                            registrar: registrar,
                            onCommit: { updated in
                                if let updated {
                                    shortcuts[id] = updated
                                } else {
                                    shortcuts.removeValue(forKey: id)
                                }
                                editing = nil
                                registrar.apply(shortcuts)
                            },
                            onCancel: {
                                editing = nil
                            }
                        )
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if registrar.conflicts.contains(id) {
                        Text(tr("In use by macOS or another app"))
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .onDisappear {
            if editing != nil {
                editing = nil
            }
            registrar.resumeAll()
        }
    }
}

private struct ShortcutRecorderPopover: View {
    let targetID: String
    let targetTitle: String
    let initialShortcut: Shortcut?
    let allShortcuts: [String: Shortcut]
    let allTargets: [(String, String)]
    @ObservedObject var registrar: ShortcutRegistrar
    let onCommit: (Shortcut?) -> Void
    let onCancel: () -> Void

    @State private var pauseID = UUID()
    @State private var draft: Shortcut?
    @State private var isRecording = true
    @State private var liveModifiers: UInt32 = 0
    @State private var invalidNotice: ShortcutValidation?

    init(
        targetID: String,
        targetTitle: String,
        initialShortcut: Shortcut?,
        allShortcuts: [String: Shortcut],
        allTargets: [(String, String)],
        registrar: ShortcutRegistrar,
        onCommit: @escaping (Shortcut?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.targetID = targetID
        self.targetTitle = targetTitle
        self.initialShortcut = initialShortcut
        self.allShortcuts = allShortcuts
        self.allTargets = allTargets
        self.registrar = registrar
        self.onCommit = onCommit
        self.onCancel = onCancel
        _draft = State(initialValue: initialShortcut)
    }

    private var conflictingTargetTitle: String? {
        guard let draft,
              let otherID = Shortcut.conflictingTarget(for: draft, excluding: targetID, in: allShortcuts) else {
            return nil
        }
        return allTargets.first(where: { $0.0 == otherID })?.1 ?? otherID
    }

    private var isSystemOccupied: Bool {
        guard let draft, conflictingTargetTitle == nil else { return false }
        return registrar.isSystemOccupied(draft)
    }

    private var presets: [Shortcut] {
        [.optionSpace, .bareF4, .doubleTap(.option)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(targetTitle)
                .font(.headline)
                .lineLimit(1)

            recorderBox

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Double-tap modifier"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(DoubleTapModifier.allCases, id: \.self) { mod in
                        let candidate = Shortcut.doubleTap(mod)
                        let selected = draft == candidate
                        Button {
                            selectPresetOrDoubleTap(candidate)
                        } label: {
                            HStack(spacing: 4) {
                                Text(mod.symbol)
                                    .font(.system(size: 13, weight: .semibold))
                                Text("×2")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                                  lineWidth: selected ? 1.4 : 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mod.localizedLabel)
                        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Quick presets"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(presets, id: \.self) { preset in
                        let selected = draft == preset
                        Button {
                            selectPresetOrDoubleTap(preset)
                        } label: {
                            Text(preset.label)
                                .font(.callout.weight(selected ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 6)
                                .background {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                                      lineWidth: selected ? 1.4 : 1)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            statusFeedback

            HStack(spacing: 8) {
                Button {
                    draft = nil
                    isRecording = false
                    liveModifiers = 0
                    invalidNotice = nil
                } label: {
                    Text(tr("Clear"))
                }
                .disabled(draft == nil)
                .accessibilityLabel(tr("Remove shortcut"))

                Spacer(minLength: 8)

                if isRecording {
                    Button {
                        registrar.endPause(pauseID)
                        onCancel()
                    } label: {
                        Text(tr("Cancel")).frame(minWidth: 72)
                    }
                    Button {
                        commitIfAllowed()
                    } label: {
                        Text(tr("Save")).frame(minWidth: 72)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(conflictingTargetTitle != nil)
                } else {
                    Button {
                        registrar.endPause(pauseID)
                        onCancel()
                    } label: {
                        Text(tr("Cancel")).frame(minWidth: 72)
                    }
                    .keyboardShortcut(.cancelAction)

                    Button {
                        commitIfAllowed()
                    } label: {
                        Text(tr("Save")).frame(minWidth: 72)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(conflictingTargetTitle != nil)
                }
            }
        }
        .padding(16)
        .frame(width: 376)
        .background {
            ShortcutKeyCaptureView(
                isRecording: $isRecording,
                liveModifiers: $liveModifiers,
                onKeyAttempt: { captured, status in
                    if let captured {
                        draft = captured
                        invalidNotice = nil
                        isRecording = false
                    } else if status != .unknownKey {
                        invalidNotice = status
                    }
                },
                onDoubleTapCaptured: { mod in
                    draft = .doubleTap(mod)
                    invalidNotice = nil
                    isRecording = false
                },
                onEscape: {
                    invalidNotice = nil
                    isRecording = false
                }
            )
            .frame(width: 0, height: 0)
        }
        .onAppear {
            registrar.beginPause(pauseID)
        }
        .onDisappear {
            registrar.endPause(pauseID)
        }
    }

    private var recorderBox: some View {
        VStack(spacing: 6) {
            Button {
                invalidNotice = nil
                liveModifiers = 0
                isRecording = true
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isRecording ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.04))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.16),
                                              lineWidth: isRecording ? 1.6 : 1)
                        }

                    recorderCenterContent
                        .padding(.horizontal, 12)
                }
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(isRecording ? tr("Recording — press keys or Esc to stop") : tr("Click to record a new shortcut"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
    }

    @ViewBuilder
    private var recorderCenterContent: some View {
        if isRecording && liveModifiers != 0 {
            let symbols = Shortcut.modifierSymbols(for: liveModifiers)
            HStack(spacing: 6) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, sym in
                    KeycapPill(text: sym, highlighted: true)
                }
                Text("+")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        } else if let draft {
            if let dt = draft.doubleTap {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        KeycapPill(text: dt.symbol, highlighted: isRecording)
                        KeycapPill(text: dt.symbol, highlighted: isRecording)
                    }
                    Text(dt.localizedLabel)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            } else {
                let tokens = draft.keycapTokens
                HStack(spacing: 6) {
                    ForEach(Array(tokens.enumerated()), id: \.offset) { idx, token in
                        if idx > 0 && tokens.count <= 3 && draft.key.count > 1 && idx == tokens.count - 1 {
                            Text("+")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        KeycapPill(text: token, highlighted: isRecording)
                    }
                }
            }
        } else {
            Text(isRecording ? tr("Press shortcut keys") : tr("Not set"))
                .font(.callout.weight(isRecording ? .medium : .regular))
                .foregroundStyle(isRecording ? Color.accentColor : Color.secondary)
        }
    }

    @ViewBuilder
    private var statusFeedback: some View {
        if let invalidNotice {
            let text = invalidNotice == .reservedBySystem
                ? tr("This shortcut is reserved or already in use.")
                : tr("Include ⌘, ⌃, or ⌥, or press F1–F19.")
            Text(text)
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let conflictTitle = conflictingTargetTitle {
            Text(String(format: tr("Already assigned to \"%@\"."), conflictTitle))
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if isSystemOccupied {
            Text(tr("In use by macOS or another app"))
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectPresetOrDoubleTap(_ shortcut: Shortcut) {
        draft = shortcut
        invalidNotice = nil
        liveModifiers = 0
        isRecording = false
    }

    private func commitIfAllowed() {
        guard conflictingTargetTitle == nil else { return }
        registrar.endPause(pauseID)
        onCommit(draft)
    }
}

private struct KeycapPill: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .padding(.horizontal, text.count > 1 ? 10 : 8)
            .frame(minWidth: 28, minHeight: 28)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(highlighted ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.08))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(highlighted ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.16),
                                  lineWidth: 1)
            }
    }
}

private struct ShortcutKeyCaptureView: NSViewRepresentable {
    @Binding var isRecording: Bool
    @Binding var liveModifiers: UInt32
    let onKeyAttempt: (Shortcut?, ShortcutValidation) -> Void
    let onDoubleTapCaptured: (DoubleTapModifier) -> Void
    let onEscape: () -> Void

    func makeNSView(context: Context) -> CaptureNSView {
        let view = CaptureNSView()
        syncCallbacks(on: view)
        view.setRecording(isRecording)
        return view
    }

    func updateNSView(_ nsView: CaptureNSView, context: Context) {
        syncCallbacks(on: nsView)
        nsView.setRecording(isRecording)
    }

    private func syncCallbacks(on view: CaptureNSView) {
        view.onLiveModifiers = { mods in
            if liveModifiers != mods { liveModifiers = mods }
        }
        view.onKeyAttempt = onKeyAttempt
        view.onDoubleTapCaptured = onDoubleTapCaptured
        view.onEscape = onEscape
    }

    final class CaptureNSView: NSView {
        var onLiveModifiers: ((UInt32) -> Void)?
        var onKeyAttempt: ((Shortcut?, ShortcutValidation) -> Void)?
        var onDoubleTapCaptured: ((DoubleTapModifier) -> Void)?
        var onEscape: (() -> Void)?

        private var recording = false
        private var localMonitor: Any?
        private var tapDetector = DoubleTapModifierDetector()

        override var acceptsFirstResponder: Bool { true }

        deinit {
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                stopMonitor()
            } else if recording {
                startMonitorIfNeeded()
                focusSelf()
            }
        }

        func setRecording(_ active: Bool) {
            if recording != active {
                recording = active
                tapDetector.reset()
                if active {
                    startMonitorIfNeeded()
                    focusSelf()
                } else {
                    onLiveModifiers?(0)
                    stopMonitor()
                }
            } else if active && localMonitor == nil && window != nil {
                startMonitorIfNeeded()
                focusSelf()
            }
        }

        private func focusSelf() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.recording, let w = self.window else { return }
                if w.firstResponder !== self {
                    w.makeFirstResponder(self)
                }
            }
        }

        private func startMonitorIfNeeded() {
            guard localMonitor == nil else { return }
            tapDetector.reset()
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, self.recording, let w = self.window, w.isVisible else {
                    return event
                }
                return self.handleEvent(event)
            }
        }

        private func stopMonitor() {
            if let localMonitor {
                NSEvent.removeMonitor(localMonitor)
                self.localMonitor = nil
            }
            tapDetector.reset()
        }

        private func handleEvent(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .flagsChanged:
                let mods = Shortcut.carbonModifiers(from: event.modifierFlags)
                onLiveModifiers?(mods)
                if let doubleTapped = tapDetector.processFlagsChanged(event.modifierFlags,
                                                                      keyCode: event.keyCode,
                                                                      timestamp: event.timestamp) {
                    onLiveModifiers?(0)
                    onDoubleTapCaptured?(doubleTapped)
                    return nil
                }
                return nil

            case .keyDown:
                tapDetector.cancelForActivity(activeModifiers: event.modifierFlags)
                onLiveModifiers?(0)
                if event.isARepeat { return nil }
                let mods = Shortcut.carbonModifiers(from: event.modifierFlags)
                if Int(event.keyCode) == kVK_Escape && mods == 0 {
                    onEscape?()
                    return nil
                }
                let result = Shortcut.fromKeyEvent(keyCode: event.keyCode, modifierFlags: event.modifierFlags)
                onKeyAttempt?(result.shortcut, result.validation)
                return nil

            case .leftMouseDown, .rightMouseDown:
                tapDetector.cancelForActivity(activeModifiers: event.modifierFlags)
                return event

            default:
                return event
            }
        }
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
