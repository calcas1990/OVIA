<div align="center">

<br>

# OVIA

**A lighter way to launch.**

macOS 26 / 27 &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; SwiftUI &amp; AppKit &nbsp;·&nbsp; MIT

English &nbsp;|&nbsp; [简体中文](README_ZH.md)

<br>

</div>

---

## Philosophy

An application launcher should feel like part of the operating system, not an extra layer placed on top of it.

OVIA is built around restraint: native Liquid Glass materials, calm geometry, direct manipulation, zero background noise, and complete local privacy. It does not phone home, does not poll the disk, and does not ask for permissions it does not need.

---

## Three Modes

OVIA offers three mutually exclusive ways to open your apps. Pick one as your single launch mode; Dock click, menu bar click, and global shortcut all invoke it consistently.

| Mode | Purpose | Default Grid |
| :--- | :--- | :--- |
| **Full Screen** | Edge-to-edge overlay respecting display safe areas and notches | `7 × 5` |
| **Window** | Continuous-corner Liquid Glass window with native traffic lights and 8-direction resize | `6 × 4` |
| **Expanded** | Icon-only floating glass bubble anchored above your Dock icon | Curated by you |

---

## Craft & Capabilities

- **Native First-Launch Layout** — Recognizes macOS system apps, Utilities, iWork, and Games on first launch and arranges them into clean, familiar pages immediately.
- **Direct Drag & Auto-Dissolve Folders** — Drag any icon onto another to create a folder with center-locked hysteresis. Remove down to one item and the folder dissolves automatically.
- **Inertial Paging & Soft Edge Fade** — Fluid trackpad paging with velocity prediction, discrete mouse-wheel coalescing, rubber-band boundaries, and soft optical edge masks.
- **Type-on-Open Search** — Window and Full Screen modes focus the search capsule the moment OVIA appears. Type immediately; press `Esc` once to clear, twice to dismiss; use arrow keys and `Return` to launch.
- **Dual-Window Organizer** — Press `⌘E` to pair your active layout with the Unorganized library. Includes elastic overscroll, top/bottom soft edge fades, undo/redo (`⌘Z`), **Return All**, **Put All Back** (system apps first, third-party apps alphabetically after), and **Save as Preset**.
- **True Liquid Glass** — Built exclusively with `NSGlassEffectView` and SwiftUI `.glassEffect`—never CSS simulations or fake blur fills. Adapts automatically to Light Mode, Dark Mode, Reduce Transparency, and Reduce Motion.
- **Eight Languages Out of the Box** — Follows the system language automatically with strict English fallback. Supports English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, and Español.
- **Optional Trackpad Gesture** — Off by default. Enable **Pinch with thumb and three fingers to open / spread to close** in Settings. Dynamically loads `MultitouchSupport.framework` only while enabled; releases completely when off.
- **Measured Lightweight Footprint** — Roughly `47 MiB` idle memory and `0.0%` idle CPU with zero telemetry, zero network requests, and zero third-party dependencies.

---

## Installation

1. Download or build `OVIA-1.0.0-arm64.dmg`.
2. Drag **OVIA.app** into **Applications**.
3. Launch OVIA from Applications or Spotlight.

> **First open for local / ad-hoc builds**
>
> Release binaries built locally are ad-hoc signed with Hardened Runtime enabled (no Developer ID certificate or Apple notarization). If macOS Gatekeeper prevents launch on a machine that downloaded an unnotarized copy, open **System Settings → Privacy & Security** and choose **Open Anyway**, or right-click **OVIA.app → Open**.

---

## Trackpad Gesture Setup

The optional thumb-and-three-fingers gesture is disabled by default so OVIA asks for no sensitive permissions at launch.

1. Open **Settings → Shortcuts** and turn on **Pinch with thumb and three fingers to open / spread to close**.
2. Click **Authorize…** when prompted to grant **Input Monitoring** permission in System Settings.
3. Click **Open Trackpad Settings…** and disable macOS **Show Desktop** under **Trackpad → More Gestures** so the spread gesture does not conflict.

Turning the toggle off unregisters all callbacks and releases every multitouch device handle immediately (`0.0%` background CPU).

---

## Building & Testing

Requires macOS 26.0+, Apple Silicon (`arm64`), and Xcode 26+ (Swift 5 language mode, zero external dependencies).

```sh
# Static analysis
./script/build_and_run.sh analyze

# Debug unit and UI lifecycle tests
./script/build_and_run.sh test

# Release stress tests (testable host, not for distribution)
./script/build_and_run.sh stress

# Standalone Release build
./script/build_and_run.sh release

# Build and verify an international UDZO DMG installer
./Scripts/package.sh
```

Build artifacts default to `.build-output` (override with `OVIA_OUTPUT_DIR`). Test data stays in a temporary directory (override with `OVIA_TEST_ROOT`).

---

## Contributing & Localization

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines and the verification checklist.

Adding a new language requires only a single translated `.lproj` folder:

1. Copy `OVIA/Resources/en.lproj/Localizable.strings` to `OVIA/Resources/<locale>.lproj/Localizable.strings` and translate every value.
2. Register the locale in `OVIA.xcodeproj/project.pbxproj` (`knownRegions`) and `AppLanguage` in `OVIA/Core/Localization.swift`.
3. Run `./script/build_and_run.sh test` to verify 100% key parity and format-specifier consistency.

---

## License

- **Source code**: Released under the [MIT License](LICENSE).
- **Brand assets**: The **OVIA** name, wordmark, and app icon remain reserved and are not licensed for trademark use or redistribution as a competing product.
