# Changelog

## 1.0.0 (Build 5) — 2026-12-28

- **Native Liquid Glass refinement**: Removed excess tint on adaptive window glass (`style = .regular`, `tintColor = nil`) and removed outer layer corner masking so macOS native specular highlights stay crisp. Full-screen backdrop switched to `.followsWindowActiveState` with subtler scrim opacity.
- **Cleaner launcher chrome**: Removed the top-right `[Organize | Settings]` capsule from the main window header; entry points remain via Dock menu, menu bar, and shortcuts (`⌘E`, `⌘,`).
- **Compact menu bar & native menu icons**: Replaced the wide menu bar wordmark with a compact 16pt square vector template icon, added 15pt template icons across menu bar and Dock menus, and switched right-click handling to native `NSMenuDelegate` attachment.
- **Settings layout & elastic overscroll**: Split all six tabs into dedicated views with responsive equal-width `SettingsActionGrid` rows (`ViewThatFits` fallback for narrow English layouts), refined `LoginSwitch` error messaging (no premature warnings before user opt-in), localized all strings, and added window-scoped rubber-band overscroll across all six tabs.
- **Optional five-finger trackpad gesture**: Added `TrackpadGestureEngine` (disabled by default) using dynamic `MultitouchSupport.framework` loading with radial-vs-translation filtering, sleep/wake handling, and Input Monitoring / Trackpad settings guidance.
- **Performance & robustness**: Made `LauncherGrid` generic (removing hot-path `AnyView`), isolated swipe offsets into `SwipeOffsetModel`, added diagonal scroll deadzone, forced jiggle reset on exit/unmount, removed blocking `io.sync` outside app termination, replaced deprecated `NSImage.lockFocus()` with `NSImage(size:flipped:drawingHandler:)`, unified resize corner hit and cursor rects, and synced minimum window size with active grid `(columns, rows)`.
- **Open-source readiness**: Added `LICENSE` (MIT), bilingual `README.md` / `README_ZH.md`, `CONTRIBUTING.md`, `SECURITY.md`, portable build/package/test scripts, and scrubbed internal process documentation.
