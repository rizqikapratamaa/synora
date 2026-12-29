# ADR-0001: Native macOS and SwiftUI Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora aims to be a lightweight, responsive, privacy-first desktop AI workspace for macOS that combines chat, runtime lifecycle management, and system resource observability without heavy runtime overhead.

## Decision
Build Synora natively in Swift 6 and SwiftUI targeting macOS 14+ (prioritizing Apple Silicon), using Swift Package Manager (`Package.swift`), Observation (`@Observable`), Swift Charts, `MenuBarExtra`, Foundation, Security, SQLite3, and Darwin/Mach/libproc system APIs, with zero third-party runtime dependencies.

## Alternatives Considered
1. **Electron / Web shell:** Rejected due to high idle RAM footprint (often 200–500 MB), non-native feel, and bundled Chromium attack surface.
2. **Flutter / React Native:** Rejected due to non-native macOS menu bar, Keychain, and system API ergonomics.
3. **AppKit-only UI:** Rejected because SwiftUI + Observation delivers faster iteration with native macOS controls, accessibility, and light/dark adaptation, while AppKit bridges remain available where needed.

## Consequences
- Low memory footprint, native macOS appearance, and direct access to Apple frameworks.
- macOS-only initial scope; cross-platform support would require separate UI layers in the future.
- Strict Swift 6 concurrency compliance is enforced at compile time.

## Implementation Implications
- `Package.swift` defines `SynoraCore` (library), `Synora` (executable), and `SynoraTests` (Swift Testing).
- UI ViewModels are `@MainActor @Observable`; services and storage are `actor` or `Sendable`.
- `scripts/build-app.sh` packages the SwiftPM executable into a launchable `Synora.app` bundle.
