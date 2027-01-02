# Contributing to OVIA

Thank you for contributing to OVIA.

## Guidelines

1. **Native & lightweight first**: Keep OVIA offline, dependency-free, and built with Swift, SwiftUI, and AppKit targeting macOS 26.0+ (`arm64`). Avoid telemetry, network calls, polling loops, or heavy third-party libraries.
2. **Respect brand assets**: Do not modify, redraw, or replace the official OVIA wordmark or icon assets in `OVIA/Resources/`.
3. **Surgical changes**: Keep pull requests focused on a single fix or feature. Match existing code style, Liquid Glass conventions, and accessibility behavior.
4. **Installer hygiene**: Packaging scripts must never modify user Finder preferences (`ShowPathbar`, `ShowStatusBar`, etc.).

## Contributing a Language

OVIA ships with 8 languages (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`) and falls back strictly to `en`. To add another language:

1. Copy `OVIA/Resources/en.lproj/Localizable.strings` to `OVIA/Resources/<locale>.lproj/Localizable.strings` and translate every value.
2. Add `<locale>` to `knownRegions` in `OVIA.xcodeproj/project.pbxproj`.
3. Add a matching case to `AppLanguage` in `OVIA/Core/Localization.swift` (and update `resolveSystemLanguageCode`).
4. Run `./Scripts/build_and_run.sh test` — `LocalizationTests` enforces 100% key equality, zero duplicate keys, and format-specifier parity.

## Verification Checklist

Before opening a pull request, ensure the following pass locally:

```sh
./Scripts/build_and_run.sh analyze
./Scripts/build_and_run.sh test
./Scripts/build_and_run.sh stress
```
