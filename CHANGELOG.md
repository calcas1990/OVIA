# Changelog

## 1.0.0 (Build 6) — 2026-12-28

- **Edge & corner geometry fix**: Restored continuous rounded-rect masking on `GlassWindowShellView`, detached `fallbackView` while Liquid Glass is active, and refreshed WindowServer shadows on init, resize, appearance change, and fade-in completion. Added a transparent `12pt` halo gutter (`QuickPanelPositioner.haloInset`) around Expanded Mode `QuickPanelShape` and clamped arrow tip control points so all four specular glass edges and the centered arrow render unbroken with zero outer rectangular frame.
- **Thumb-and-three-fingers gesture wording**: Aligned UI copy, localization across all 8 languages, and docs with macOS terminology ("Pinch with thumb and three fingers to open / spread to close") and added explicit 4-contact pinch/spread coverage in `TrackpadGestureTests`.
- **Type-on-open search focus**: Automatically focuses the search field when opening Window or Full Screen mode (excluding Organize and Expanded modes), clears query on first `Esc` and dismisses on second, supports arrow/return launching, and keeps `⌘←` / `⌘→` paging active when search text is empty.
- **Organizer panel polish & Put All Back**: Shared `ElasticOverScrollModifier` with the Unorganized library panel, added symmetric top/bottom soft linear-gradient fade masks with matching safe padding, and added the `.putAllBack` icon button to restore all unorganized apps in canonical system-first / third-party-after order with full `⌘Z` undo and cancel support.
- **Global 8-language localization & international DMG**: Added `zh-Hant`, `ja`, `ko`, `de`, `fr`, and `es` alongside `en` and `zh-Hans`, strict English fallback, native-name language selector, automated key/placeholder/layout tests, and updated the DMG installer prompt to `"Drag OVIA to Applications"`.
- **Editorial documentation**: Rewrote `README.md`, `README_ZH.md`, and `CONTRIBUTING.md` in a restrained minimalist layout.

## 1.0.0 (Build 5) — 2026-12-28

- **Native Liquid Glass refinement**: Removed excess tint on adaptive window glass (`style = .regular`, `tintColor = nil`) and removed outer layer corner masking so macOS native specular highlights stay crisp. Full-screen backdrop switched to `.followsWindowActiveState` with subtler scrim opacity.
- **Cleaner launcher chrome**: Removed the top-right `[Organize | Settings]` capsule from the main window header; entry points remain via Dock menu, menu bar, and shortcuts (`⌘E`, `⌘,`).
- **Compact menu bar & native menu icons**: Replaced the wide menu bar wordmark with a compact 16pt square vector template icon, added 15pt template icons across menu bar and Dock menus, and switched right-click handling to native `NSMenuDelegate` attachment.
- **Settings layout & elastic overscroll**: Split all six tabs into dedicated views with responsive equal-width `SettingsActionGrid` rows (`ViewThatFits` fallback for narrow English layouts), refined `LoginSwitch` error messaging (no premature warnings before user opt-in), localized all strings, and added window-scoped rubber-band overscroll across all six tabs.
- **Optional five-finger trackpad gesture**: Added `TrackpadGestureEngine` (disabled by default) using dynamic `MultitouchSupport.framework` loading with radial-vs-translation filtering, sleep/wake handling, and Input Monitoring / Trackpad settings guidance.
- **Performance & robustness**: Made `LauncherGrid` generic (removing hot-path `AnyView`), isolated swipe offsets into `SwipeOffsetModel`, added diagonal scroll deadzone, forced jiggle reset on exit/unmount, removed blocking `io.sync` outside app termination, replaced deprecated `NSImage.lockFocus()` with `NSImage(size:flipped:drawingHandler:)`, unified resize corner hit and cursor rects, and synced minimum window size with active grid `(columns, rows)`.
- **Open-source readiness**: Added `LICENSE` (MIT), bilingual `README.md` / `README_ZH.md`, `CONTRIBUTING.md`, `SECURITY.md`, portable build/package/test scripts, and scrubbed internal process documentation.
