# Distribution, Signing, and Sandboxing

## Provisional Identity
- Product Name: `Synora` (provisional until trademark/domain verification)
- Bundle Identifier: `dev.synora.app` (provisional)
- License: MIT (original Synora code only; external runtimes like Ollama and downloaded model weights keep their own licenses)

## Build Modes

### 1. Unsigned / Ad-Hoc Local Development Build
```bash
./scripts/build-app.sh
open build/Synora.app
```
`scripts/build-app.sh` compiles the SwiftPM release binary (`swift build -c release`) and assembles `build/Synora.app` with `Contents/Info.plist`, `Contents/PkgInfo`, `Contents/MacOS/Synora`, and the app icon at `Contents/Resources/AppIcon.icns`. By default it applies ad-hoc signing (`codesign --force --deep --sign -`) if `codesign` is available so local macOS execution works smoothly without fabricating a Developer ID identity.

#### App icon
The logo lives in `assets/` (`synora-logo.svg` and `synora-logo.png`). `Synora/Resources/AppIcon.icns` is generated from the SVG and committed. After changing the logo, regenerate it from the repository root:
```bash
swift scripts/make-app-icon.swift
```

### 2. Developer ID Signed & Notarized Release (Future Official Releases)
Prerequisites for public DMG / Homebrew Cask distribution:
1. Active Apple Developer Program membership and `Developer ID Application` certificate.
2. Hardened Runtime enabled (`--options runtime`).
3. Submission via `xcrun notarytool submit` and stapling via `xcrun stapler staple`.
4. Packaging into a signed `.dmg` uploaded to GitHub Releases with SHA-256 checksums, plus a Homebrew Cask formula referencing the release artifact.

## App Sandbox Trade-Offs (ADR-0022)
Synora intentionally targets direct macOS distribution outside the Mac App Store sandbox because:
- Launching user-installed Homebrew executables (`/opt/homebrew/bin/ollama`) and reading external `ollama` server/runner process stats via `libproc` are restricted under standard App Sandbox entitlements.
- Synora compensates with strict least-privilege engineering: loopback-only binding, Keychain credentials, validated executable paths, no root access, and no private APIs.

## Platform Support Status
- **Apple Silicon (`arm64`):** Primary target, built and tested.
- **Intel (`x86_64`):** Not verified; Synora does not claim verified Intel compatibility until built and tested on Intel hardware.
