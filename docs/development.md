# Development Guide

## Prerequisites

- **macOS 14.0+** (Apple Silicon prioritized; developed and verified on macOS 27.3.1 arm64).
- **Xcode 16+ / Swift 6.0+** (verified with Xcode 27.3 / Swift 6.4.4).
- **Optional for live local inference:** Native [Ollama](https://ollama.com) installed via Homebrew (`brew install ollama`) or `Ollama.app`. **Ollama is NOT required to build or run the automated test suite.**

## Commands

```bash
# Build debug binaries
swift build

# Run full automated test suite (uses mocked HTTP/process abstractions; zero network/downloads)
swift test

# Build release binary and package into a launchable macOS .app bundle
./scripts/build-app.sh

# Launch the packaged app
open build/Synora.app
```

You can also open `Package.swift` directly in Xcode (`open Package.swift`) to run, debug, and use SwiftUI previews.

## Project Layout Conventions

- Add new domain models in `Synora/Core/Domain/` as `Sendable` structs/enums.
- Keep SwiftUI views thin; place business logic in Services and `@MainActor @Observable` ViewModels.
- Reuse design system tokens and components from `Synora/DesignSystem/`.
- Add unit tests in `Tests/SynoraTests/` for every behavioral change.

## Troubleshooting

- **Ollama not detected:** Install Ollama via Homebrew (`brew install ollama`) or `Ollama.app`, or set a custom validated executable path in **Runtimes** or **Settings**.
- **External Ollama already running:** Synora automatically detects an active server on `127.0.0.1:11434` and enters **Attach-Only** mode so it never conflicts with or terminates your existing service.
- **Keychain prompts on unsigned builds:** Ad-hoc or unsigned development builds may prompt macOS Keychain authorization when reading stored cloud API keys. See [docs/distribution.md](distribution.md).
