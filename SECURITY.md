# Security Policy

## Scope & Privacy Model

OVIA is a fully offline macOS application launcher. It makes no network requests, collects no analytics or telemetry, and stores all user configuration and layout backups locally.

Optional features that touch sensitive macOS capabilities are disabled by default and require explicit user action:
- **Open at login**: Registered via `SMAppService.mainApp` only when toggled by the user.
- **Trackpad pinch/spread gesture (`Apps`)**: Disabled by default; dynamically loads `MultitouchSupport.framework` for 3-, 4-, and 5-finger radial pinch/spread detection only when enabled, performs strictly read-only conflict checks against macOS trackpad preferences, and requires explicit macOS **Input Monitoring** permission.

## Reporting a Vulnerability

If you discover a security or privacy issue, please do **not** open a public issue with sensitive details. Report it privately through **GitHub Security Advisories** on the repository.

Please include:
- A clear description of the issue and its potential impact.
- Steps to reproduce or a minimal proof of concept.
- Your macOS version, architecture, and OVIA version/build number.
