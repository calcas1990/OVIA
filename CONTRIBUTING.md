# Contributing to OVIA

Thank you for your interest in contributing to OVIA!

## Guidelines

1. **Native & lightweight first**: Keep OVIA offline, dependency-free, and built with Swift, SwiftUI, and AppKit targeting macOS 26.0+ (`arm64`). Avoid telemetry, network calls, polling loops, or heavy third-party libraries.
2. **Respect brand assets**: Do not modify, redraw, or replace the official OVIA wordmark or icon assets in `OVIA/Resources/`.
3. **Surgical changes**: Keep pull requests focused on a single bug fix or feature. Match existing code style, localization conventions (`en.lproj` and `zh-Hans.lproj`), and accessibility behavior.
4. **Installer hygiene**: Packaging scripts must never modify user Finder preferences (`ShowPathbar`, `ShowStatusBar`, etc.).

## Verification Checklist

Before submitting a pull request, please ensure the following pass locally:

```sh
./script/build_and_run.sh analyze
./script/build_and_run.sh test
./script/build_and_run.sh stress
```
