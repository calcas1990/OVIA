# OVIA

[简体中文](README_ZH.md) | English

An offline, lightweight, native macOS application launcher built with Swift, SwiftUI, and AppKit. Designed for Apple Silicon and macOS 26+, featuring Liquid Glass surfaces, three mutually exclusive launch modes, drag-and-drop grouping, dual-window organizing, multiple presets, and zero telemetry.

## Features

- **Three launch modes**:
  - **Full Screen**: Full-viewport overlay respecting display safe areas and notches, defaulting to a `7×5` grid.
  - **Window**: Borderless continuous-corner Liquid Glass window with native traffic lights, 8-direction resizing, blank-space dragging, and a fixed `6×4` grid.
  - **Expanded (Quick Panel)**: Compact icon-only glass bubble anchored near the Dock icon containing only apps you manually add.
- **Native interactions**: Smooth trackpad paging with soft edge fade, discrete mouse-wheel coalescing, inertial snap-back, drag-to-group with auto-dissolve when only one app remains, and offline search (name, English, pinyin, and initials).
- **Dual-window organizer**: Enter Organize Mode via `⌘E`, Dock menu, or menu bar to manage apps between the active layout and the Unorganized library, with undo/redo, return-all, and save-as-preset controls.
- **Optional five-finger trackpad gesture**: Disabled by default. Uses dynamic symbol loading (`dlopen` on `MultitouchSupport.framework`) only when explicitly enabled, with zero idle CPU usage when disabled.
- **Local-first & resilient**: Versioned atomic JSON persistence with automatic/manual backups, import/export presets, and zero network calls or analytics.
- **Bilingual UI**: Automatic system language detection with Simplified Chinese and English support.

## Requirements

- macOS 26.0 or later (tested on macOS 27.3)
- Apple Silicon (`arm64`)
- Xcode 26+ (tested on Xcode 27.3, Swift 5 language mode)
- Zero external package dependencies

## Build & Test

All commands run from the repository root. Build products default to `.build-output` (override with `OVIA_OUTPUT_DIR`) and test data defaults to a temporary directory (override with `OVIA_TEST_ROOT`).

```sh
# Static analysis
./script/build_and_run.sh analyze

# Debug unit & UI lifecycle tests
./script/build_and_run.sh test

# Release stress tests (testable host, not for distribution)
./script/build_and_run.sh stress

# Standalone Release build
./script/build_and_run.sh release

# Build and verify a local UDZO DMG installer
./Scripts/package.sh
```

> **Note on signing**: Local builds use ad-hoc signing with Hardened Runtime enabled (no Developer ID or notarization). macOS Gatekeeper may require manual approval for self-built copies distributed across machines.

## Optional Five-Finger Trackpad Gesture

1. Open **Settings → Shortcuts** and enable **Five-finger pinch to open / spread to dismiss**.
2. Grant **Input Monitoring** permission when prompted so macOS allows reading multitouch contact frames.
3. Open **System Settings → Trackpad → More Gestures** and disable **Show Desktop** to avoid conflicting with the five-finger spread gesture.

When disabled, OVIA unregisters all callbacks and releases multitouch devices completely (`0.0%` background CPU).

## License & Trademarks

- Source code is licensed under the [MIT License](LICENSE).
- The **OVIA** name, wordmark, and app icon assets are reserved brand assets and are not licensed for trademark use or redistribution as a competing product.
