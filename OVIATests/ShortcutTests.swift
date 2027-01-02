import AppKit
import Carbon
import XCTest
@testable import OVIA

final class ShortcutTests: XCTestCase {
    func testSingleModifierSafeKeysAndTypingProtection() {
        // A. Single modifier (⌥, ⌃, ⌘) + Space / Tab / Return / Arrows
        for mod in [UInt32(optionKey), UInt32(controlKey), UInt32(cmdKey)] {
            for (key, expectedCode) in [
                ("Space", kVK_Space),
                ("Tab", kVK_Tab),
                ("Return", kVK_Return),
                ("←", kVK_LeftArrow),
                ("→", kVK_RightArrow),
                ("↑", kVK_UpArrow),
                ("↓", kVK_DownArrow)
            ] {
                let s = Shortcut(key: key, modifiers: mod)
                XCTAssertTrue(s.isValid, "Expected valid single-modifier shortcut for \(s.canonicalLabel)")
                XCTAssertEqual(s.validation, .valid)
                XCTAssertEqual(s.code, UInt32(expectedCode))
            }
        }

        // Single ⇧ + Space / Tab / Return / Arrows must be rejected to protect typing & text selection
        for key in ["Space", "Tab", "Return", "←", "→", "↑", "↓"] {
            let s = Shortcut(key: key, modifiers: UInt32(shiftKey))
            XCTAssertFalse(s.isValid, "⇧+\(key) must be blocked")
            XCTAssertEqual(s.validation, .requiresModifier)
            XCTAssertNil(s.code)
        }

        // Single ⌃ or ⌘ + letters / digits are allowed
        for mod in [UInt32(controlKey), UInt32(cmdKey)] {
            for key in ["A", "K", "Z", "0", "4", "9"] {
                let s = Shortcut(key: key, modifiers: mod)
                XCTAssertTrue(s.isValid, "Expected valid shortcut for \(s.canonicalLabel)")
                XCTAssertNotNil(s.code)
            }
        }

        // Bare characters, bare ⌥ + letter/digit/symbol, and bare ⇧ + letter/digit/symbol MUST be rejected
        for mod in [UInt32(0), UInt32(optionKey), UInt32(shiftKey)] {
            for key in ["A", "O", "Z", "0", "1", "9", ";", "/", "-"] {
                let s = Shortcut(key: key, modifiers: mod)
                XCTAssertFalse(s.isValid, "Dangerous typing combination \(s.canonicalLabel) must be blocked")
                XCTAssertEqual(s.validation, .requiresModifier)
                XCTAssertNil(s.code)
            }
        }
        for bareSpecial in ["Space", "Tab", "Return", "←", "→", "↑", "↓"] {
            let s = Shortcut(key: bareSpecial, modifiers: 0)
            XCTAssertFalse(s.isValid)
            XCTAssertEqual(s.validation, .requiresModifier)
            XCTAssertNil(s.code)
        }
    }

    func testBareFunctionKeysF1ThroughF19AndMultiModifiers() {
        // B. Bare function keys F1–F19 (especially classic Mac Launchpad F4)
        XCTAssertEqual(Shortcut.bareF4.code, UInt32(kVK_F4))
        XCTAssertTrue(Shortcut.bareF4.isValid)
        XCTAssertEqual(Shortcut.bareF4.label, "F4")

        for n in 1...19 {
            let bare = Shortcut(key: "F\(n)", modifiers: 0)
            XCTAssertTrue(bare.isValid, "Bare F\(n) should be valid")
            XCTAssertNotNil(bare.code)

            for singleMod in [UInt32(optionKey), UInt32(controlKey), UInt32(cmdKey), UInt32(shiftKey)] {
                let withSingle = Shortcut(key: "F\(n)", modifiers: singleMod)
                XCTAssertTrue(withSingle.isValid)
                XCTAssertEqual(withSingle.code, bare.code)
            }
        }

        // C. All 11 multi-modifier combinations (2–4 modifiers) + Space, letters, digits, F-keys, symbols
        let multiCombos: [UInt32] = [
            UInt32(controlKey | optionKey),
            UInt32(controlKey | shiftKey),
            UInt32(optionKey | cmdKey),
            UInt32(controlKey | cmdKey),
            UInt32(optionKey | shiftKey),
            UInt32(shiftKey | cmdKey),
            UInt32(controlKey | optionKey | shiftKey),
            UInt32(controlKey | shiftKey | cmdKey),
            UInt32(optionKey | shiftKey | cmdKey),
            UInt32(controlKey | optionKey | cmdKey),
            UInt32(controlKey | optionKey | shiftKey | cmdKey)
        ]
        XCTAssertEqual(multiCombos.count, 11)

        for mods in multiCombos {
            for key in ["Space", "A", "7", "F4", "F19", "/"] {
                let s = Shortcut(key: key, modifiers: mods)
                XCTAssertTrue(s.isValid, "Multi-modifier \(s.canonicalLabel) should be valid")
                XCTAssertNotNil(s.code)
            }
        }

        // Hard-reserved macOS system shortcuts remain blocked
        for reserved in [
            Shortcut(key: "Q", modifiers: UInt32(controlKey | cmdKey)),
            Shortcut(key: "F", modifiers: UInt32(controlKey | cmdKey)),
            Shortcut(key: "H", modifiers: UInt32(optionKey | cmdKey)),
            Shortcut(key: "W", modifiers: UInt32(optionKey | cmdKey)),
            Shortcut(key: "D", modifiers: UInt32(optionKey | cmdKey)),
            Shortcut(key: "M", modifiers: UInt32(optionKey | cmdKey))
        ] {
            XCTAssertFalse(reserved.isValid)
            XCTAssertEqual(reserved.validation, .reservedBySystem)
            XCTAssertNil(reserved.code)
        }

        // Hardware extra flags (.function, .numericPad, .capsLock) are stripped cleanly during recording
        let f4Captured = Shortcut.fromKeyEvent(keyCode: UInt16(kVK_F4), modifierFlags: [.function])
        XCTAssertEqual(f4Captured.shortcut, .bareF4)
        XCTAssertEqual(f4Captured.validation, .valid)

        let optSpaceCaptured = Shortcut.fromKeyEvent(keyCode: UInt16(kVK_Space), modifierFlags: [.option, .capsLock])
        XCTAssertEqual(optSpaceCaptured.shortcut, .optionSpace)

        let optLeftCaptured = Shortcut.fromKeyEvent(keyCode: UInt16(kVK_LeftArrow), modifierFlags: [.option, .numericPad, .function])
        XCTAssertEqual(optLeftCaptured.shortcut, Shortcut(key: "←", modifiers: UInt32(optionKey)))

        let bareACaptured = Shortcut.fromKeyEvent(keyCode: UInt16(kVK_ANSI_A), modifierFlags: [])
        XCTAssertNil(bareACaptured.shortcut)
        XCTAssertEqual(bareACaptured.validation, .requiresModifier)

        let optACaptured = Shortcut.fromKeyEvent(keyCode: UInt16(kVK_ANSI_A), modifierFlags: [.option])
        XCTAssertNil(optACaptured.shortcut)
        XCTAssertEqual(optACaptured.validation, .requiresModifier)
    }

    func testDoubleTapModifierStateMachineAllBranches() {
        var detector = DoubleTapModifierDetector()

        // 1. Clean double-tap hit for all four modifiers (⌥, ⌘, ⌃, ⇧)
        let pairs: [(DoubleTapModifier, NSEvent.ModifierFlags)] = [
            (.option, .option),
            (.command, .command),
            (.control, .control),
            (.shift, .shift)
        ]
        var t = 1.0
        for (expected, flag) in pairs {
            XCTAssertNil(detector.processFlagsChanged(flag, timestamp: t))
            XCTAssertNil(detector.processFlagsChanged([], timestamp: t + 0.08))
            XCTAssertNil(detector.processFlagsChanged(flag, timestamp: t + 0.22))
            XCTAssertEqual(detector.processFlagsChanged([], timestamp: t + 0.30), expected)
            // Immediate 3rd tap must NOT fire a second time without another pair
            XCTAssertNil(detector.processFlagsChanged(flag, timestamp: t + 0.38))
            XCTAssertNil(detector.processFlagsChanged([], timestamp: t + 0.44))
            detector.reset()
            t += 2.0
        }

        // Exact boundary thresholds (press = 0.28s, interval = 0.32s) with Caps Lock active
        XCTAssertNil(detector.processFlagsChanged([.option, .capsLock], timestamp: 20.00))
        XCTAssertNil(detector.processFlagsChanged([.capsLock], timestamp: 20.28))
        XCTAssertNil(detector.processFlagsChanged([.option, .capsLock], timestamp: 20.60))
        XCTAssertEqual(detector.processFlagsChanged([.capsLock], timestamp: 20.88), .option)

        // 2. Timeout expiration (> 0.32s between first release and second press)
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 30.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 30.08))
        // 0.36s after release (> 0.32s): does NOT complete old double-tap, starts a fresh first tap
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 30.44))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 30.52))
        // Follow-up tap within 0.16s completes the new pair cleanly
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 30.68))
        XCTAssertEqual(detector.processFlagsChanged([], timestamp: 30.75), .option)

        // 3. Long-press cancellation (> 0.28s press duration on either tap)
        detector.reset()
        // First tap held 0.31s -> cancelled
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 40.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 40.31))
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 40.42))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 40.49))

        detector.reset()
        // First tap short (0.07s), second tap held 0.30s -> cancelled
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 42.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 42.07))
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 42.20))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 42.50))

        // 4. Intervening ordinary key, mouse click, chorded modifiers, Caps Lock, or Fn key aborts immediately
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 50.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 50.06))
        detector.cancelForActivity() // e.g. typed a key or clicked mouse between taps
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 50.15))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 50.21))

        // Pressing ⌘+C (key pressed while ⌘ is still down) contaminates until release
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 52.00))
        detector.cancelForActivity(activeModifiers: [.command])
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 52.08))
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 52.18))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 52.24))

        // Multi-modifier chord (⌥ + ⌘) aborts and waits for full release
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 54.00))
        XCTAssertNil(detector.processFlagsChanged([.option, .command], timestamp: 54.04))
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 54.09))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 54.13))
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 54.22))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 54.28))

        // Caps Lock key press (57) or Fn/Globe press (63) aborts
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.shift, timestamp: 56.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 56.06))
        XCTAssertNil(detector.processFlagsChanged([], keyCode: UInt16(kVK_CapsLock), timestamp: 56.12))
        XCTAssertNil(detector.processFlagsChanged(.shift, timestamp: 56.18))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 56.24))

        // 5. Switching modifiers resets tracking to the new modifier
        detector.reset()
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 60.00))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 60.06))
        // Switch to ⌘: drops ⌥ and starts first tap of ⌘
        XCTAssertNil(detector.processFlagsChanged(.command, timestamp: 60.16))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 60.22))
        // Alternating back to ⌥ (⌥ -> ⌘ -> ⌥) must NOT trigger ⌥
        XCTAssertNil(detector.processFlagsChanged(.option, timestamp: 60.32))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 60.38))
        // Two consecutive taps of ⌃ after switching triggers ⌃ cleanly
        XCTAssertNil(detector.processFlagsChanged(.control, timestamp: 60.48))
        XCTAssertNil(detector.processFlagsChanged([], timestamp: 60.54))
        XCTAssertNil(detector.processFlagsChanged(.control, timestamp: 60.68))
        XCTAssertEqual(detector.processFlagsChanged([], timestamp: 60.74), .control)
    }

    func testLegacyBuild8BackwardCompatibilityAndRoundTripCoding() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        // Legacy Build 8 JSON payloads (without `doubleTap`, including legacy `"␣"` Space glyph)
        let legacyCtrlOptO = try decoder.decode(Shortcut.self, from: Data(#"{"key":"O","modifiers":6144}"#.utf8))
        XCTAssertEqual(legacyCtrlOptO, Shortcut(key: "O", modifiers: UInt32(controlKey | optionKey)))
        XCTAssertNil(legacyCtrlOptO.doubleTap)
        XCTAssertEqual(legacyCtrlOptO.code, UInt32(kVK_ANSI_O))

        let legacyOptCmdSpace = try decoder.decode(Shortcut.self, from: Data(#"{"key":"␣","modifiers":2304}"#.utf8))
        XCTAssertEqual(legacyOptCmdSpace.key, "Space")
        XCTAssertEqual(legacyOptCmdSpace.modifiers, UInt32(optionKey | cmdKey))
        XCTAssertEqual(legacyOptCmdSpace.code, UInt32(kVK_Space))

        // Full legacy Build 8 Preferences JSON migration
        let presetID = UUID().uuidString
        let legacyPrefsJSON = """
        {
          "launchMode": "window",
          "customApps": ["file:///Applications/Safari.app/"],
          "shortcuts": {
            "launch": {"key": "␣", "modifiers": 2304},
            "\(presetID)": {"key": "F10", "modifiers": 6144}
          }
        }
        """
        let prefs = try decoder.decode(Preferences.self, from: Data(legacyPrefsJSON.utf8))
        XCTAssertEqual(prefs.shortcuts[Preferences.primaryShortcutKey], Shortcut(key: "Space", modifiers: UInt32(optionKey | cmdKey)))
        XCTAssertEqual(prefs.shortcuts[presetID], Shortcut(key: "F10", modifiers: UInt32(controlKey | optionKey)))

        // Round-trip encoding/decoding of all 4 new trigger families
        let samples: [Shortcut] = [
            .optionSpace,
            .controlSpace,
            .commandSpace,
            .bareF4,
            Shortcut(key: "F19", modifiers: 0),
            Shortcut(key: "Return", modifiers: UInt32(optionKey)),
            Shortcut(key: "Space", modifiers: UInt32(optionKey | shiftKey)),
            Shortcut(key: "K", modifiers: UInt32(shiftKey | cmdKey)),
            .doubleTap(.option),
            .doubleTap(.command),
            .doubleTap(.control),
            .doubleTap(.shift)
        ]
        for sample in samples {
            XCTAssertTrue(sample.isValid, "Sample \(sample.canonicalLabel) should be valid")
            let data = try encoder.encode(sample)
            let decoded = try decoder.decode(Shortcut.self, from: data)
            XCTAssertEqual(decoded, sample)
        }
    }

    @MainActor
    func testInAppDuplicateSlotConflictAndRegistrarPauseResume() {
        let presetA = UUID().uuidString
        let presetB = UUID().uuidString
        let table: [String: Shortcut] = [
            Preferences.primaryShortcutKey: .optionSpace,
            presetA: .bareF4,
            presetB: .doubleTap(.option)
        ]

        // Editing the same slot itself does not report a self-conflict
        XCTAssertNil(Shortcut.conflictingTarget(for: .optionSpace, excluding: Preferences.primaryShortcutKey, in: table))
        XCTAssertNil(Shortcut.conflictingTarget(for: .bareF4, excluding: presetA, in: table))
        XCTAssertNil(Shortcut.conflictingTarget(for: .doubleTap(.option), excluding: presetB, in: table))

        // Assigning an already-used trigger to another slot detects the exact conflicting target
        XCTAssertEqual(Shortcut.conflictingTarget(for: .optionSpace, excluding: presetA, in: table), Preferences.primaryShortcutKey)
        XCTAssertEqual(Shortcut.conflictingTarget(for: .bareF4, excluding: presetB, in: table), presetA)
        XCTAssertEqual(Shortcut.conflictingTarget(for: .doubleTap(.option), excluding: Preferences.primaryShortcutKey, in: table), presetB)
        XCTAssertNil(Shortcut.conflictingTarget(for: .doubleTap(.command), excluding: presetA, in: table))

        // Registrar pause/resume symmetry and non-crashing conflict handling
        let registrar = ShortcutRegistrar()
        let unlikelySystemKey = Shortcut(key: "F19", modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey))
        registrar.apply([
            Preferences.primaryShortcutKey: unlikelySystemKey,
            presetA: .doubleTap(.option)
        ])
        XCTAssertFalse(registrar.isPaused)
        XCTAssertFalse(registrar.conflicts.contains(presetA))

        let pauseToken = UUID()
        registrar.beginPause(pauseToken)
        XCTAssertTrue(registrar.isPaused)

        // Symmetrical resume restores bindings cleanly
        registrar.endPause(pauseToken)
        XCTAssertFalse(registrar.isPaused)
        XCTAssertFalse(registrar.conflicts.contains(presetA))

        // Duplicate double-tap across two slots marks the second slot in conflicts without crashing
        registrar.apply([
            "slot1": .doubleTap(.command),
            "slot2": .doubleTap(.command)
        ])
        XCTAssertEqual(registrar.conflicts, ["slot2"])

        registrar.apply([:])
        XCTAssertTrue(registrar.conflicts.isEmpty)
    }

    @MainActor
    func testRegistrarPauseTokenRefCountCrossRowSwitchAndLifecycleRecovery() {
        let dir = TestPaths.unique("ShortcutPauseLifecycle")
        defer { try? FileManager.default.removeItem(at: dir) }

        let host = Controller()
        let session = Session(directory: dir)
        host.s = session
        session.host = host
        defer { session.index.stop() }

        let registrar = host.registrar
        registrar.apply([Preferences.primaryShortcutKey: .doubleTap(.option)])
        XCTAssertFalse(registrar.isPaused)

        // 1. Cross-row popover switch: Row B opens before Row A disappears;
        //    Row A's endPause must NOT prematurely resume hotkeys while Row B is still recording.
        let tokenRowA = UUID()
        let tokenRowB = UUID()
        registrar.beginPause(tokenRowA)
        XCTAssertTrue(registrar.isPaused)

        registrar.beginPause(tokenRowB)
        XCTAssertTrue(registrar.isPaused)

        registrar.endPause(tokenRowA)
        XCTAssertTrue(registrar.isPaused, "Ending Row A's token must keep registrar paused while Row B holds its token")

        // Duplicate endPause for an already-released token is an idempotent no-op.
        registrar.endPause(tokenRowA)
        XCTAssertTrue(registrar.isPaused)

        registrar.endPause(tokenRowB)
        XCTAssertFalse(registrar.isPaused, "Releasing the final token must restore global hotkeys")
        XCTAssertTrue(registrar.conflicts.isEmpty)

        // 2. Closing the Settings window via windowWillClose tears down contentView and forces resumeAll().
        let settingsWin1 = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settingsWin1.isReleasedWhenClosed = false
        settingsWin1.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 520))
        host.settings = settingsWin1
        registrar.beginPause(UUID())
        XCTAssertTrue(registrar.isPaused)

        host.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: settingsWin1))
        XCTAssertNil(host.settings)
        XCTAssertNil(settingsWin1.contentView, "windowWillClose must clear Settings contentView to tear down capture monitors")
        XCTAssertFalse(registrar.isPaused, "windowWillClose must unconditionally resume hotkeys")
        settingsWin1.close()

        // Also verify windowShouldClose path (user clicking red close button / Cmd+W).
        let settingsWin2 = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settingsWin2.isReleasedWhenClosed = false
        settingsWin2.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 520))
        host.settings = settingsWin2
        registrar.beginPause(UUID())
        XCTAssertTrue(registrar.isPaused)

        XCTAssertTrue(host.windowShouldClose(settingsWin2))
        XCTAssertNil(host.settings)
        XCTAssertNil(settingsWin2.contentView)
        XCTAssertFalse(registrar.isPaused, "windowShouldClose on Settings must unconditionally resume hotkeys")
        settingsWin2.close()

        // 3. App switching to background (applicationDidResignActive) clears all pause tokens and resumes hotkeys.
        registrar.beginPause(UUID())
        registrar.beginPause(UUID())
        XCTAssertTrue(registrar.isPaused)

        host.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
        XCTAssertFalse(registrar.isPaused, "applicationDidResignActive must resume all paused shortcut tokens")
    }
}
