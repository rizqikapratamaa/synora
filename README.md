<p align="center">
  <img src="assets/synora-logo.svg" alt="Synora logo: two interlocking violet rings" width="128" height="128">
</p>

# Synora

**Intelligence, in sync.**  
*Every model. Every modality. One workspace. Your control.*

Synora is an open-source, native macOS AI workspace built in Swift 6 and SwiftUI that unifies local and cloud intelligence across **text, voice, vision, OCR, and documents** in a single lightweight application—combining conversational AI, native local runtime lifecycle management, unified-memory resource observability, and privacy-first orchestration.

---

## Core Pillars

1. **Chat, Voice & Vision** — Native streaming chat across local and cloud models with Markdown rendering, syntax-highlighted copyable code blocks, collapsible reasoning traces, **composer voice dictation**, **read-aloud TTS**, **dedicated half-duplex Voice Mode**, **Audio Transcription workspace** (TXT/Markdown/SRT/WebVTT/JSON export), **multimodal image/screenshot attachments** (paste, drag-drop, EXIF stripping, resizing), **native Apple Vision OCR**, and **incremental PDFKit document understanding**.
2. **Manage** — Native macOS Ollama discovery and lifecycle control (managed subprocesses vs. safe attach-only external server mode), installed/loaded local model management (streaming pull & cancel, digest-diff refresh, load/unload, confirmed deletion), and BYOK cloud providers (OpenAI, Anthropic, Google Gemini, OpenRouter, custom OpenAI-compatible endpoints) backed by macOS Keychain.
3. **Observe** — Provenance-labeled Inference Inspector (TTFT, load duration, throughput, tokens, estimated cost), active Synora session tracking, Apple Silicon unified memory / pressure / swap / CPU / process telemetry using public Mach, `sysctl`, and `libproc` APIs, and `Decimal` cloud usage accounting.
4. **Orchestrate** — Strict **Local-Only Mode**, explicit **Local-to-Cloud transfer authorization**, conservative 16 GB Apple Silicon resource profiles with hysteresis and active-request protection, and opt-in explainable model routing.

## Design Principles

- **Native-first & lightweight:** Pure Swift 6, SwiftUI, Observation, Swift Charts, SQLite3, Security (Keychain), and public Darwin/Mach/libproc APIs. Zero Electron, zero Docker requirement, zero third-party runtime dependencies.
- **Local-first & offline-capable:** Core local workflows run completely offline with no accounts, no telemetry, and no Synora backend.
- **Privacy-first:** API keys live exclusively in macOS Keychain; local conversations are never silently transmitted to cloud APIs; model output is rendered strictly as untrusted text.
- **Honest observability:** Every metric distinguishes *Measured*, *Runtime/Provider-Reported*, *Estimated*, and *Unavailable* values (for example, GPU utilization is reported as Unavailable without privileged/private APIs).

## Quick Start

### Prerequisites
- macOS 14.0+ (Apple Silicon `arm64` prioritized)
- Xcode 16+ / Swift 6.0+
- Optional for live local inference: native [Ollama](https://ollama.com) (`brew install ollama` or `Ollama.app`)

### Build, Test & Run

```bash
# Build debug target
swift build

# Run full automated Swift Testing suite (deterministic mocks; zero network/downloads)
swift test

# Build release native macOS app bundle (ad-hoc signed locally)
./scripts/build-app.sh

# Launch Synora
open build/Synora.app

# Optional: install it (quit Synora first)
ditto build/Synora.app /Applications/Synora.app
```

You can also open [Package.swift](Package.swift) directly in Xcode.

## Repository Structure

- [Synora/App/](Synora/App/) — `@main SynoraApp` (`WindowGroup`, `MenuBarExtra`, `Settings`) and `AppContainer`
- [Synora/Core/](Synora/Core/) — Domain models, HTTP/SSE/NDJSON streaming, native SQLite3 persistence (`PRAGMA user_version` migrations), Keychain security, input validators, redacting logger
- [Synora/Providers/](Synora/Providers/) — `InferenceProvider` / `ModelCatalogProvider` abstractions and Ollama, OpenAI-compatible/OpenRouter, Anthropic, and Gemini adapters
- [Synora/Runtime/](Synora/Runtime/) — `RuntimeManager` abstraction, `OllamaDiscovery`, and `OllamaRuntimeManager`
- [Synora/Services/](Synora/Services/) — Lifecycle (`ApplicationLifecycleCoordinator`, `ManagedProcessRegistry`, `ProcessIdentityInspector`), Conversations, Context, Model Management, Resource Monitoring & Policies, Multimodal Resource Scheduler, Audio/Speech/Vision/OCR/Documents, Local Proxy, Benchmarking, Knowledge Base (RAG), Tools/MCP, Session Tracking, Usage Accounting, Model Routing
- [Synora/DesignSystem/](Synora/DesignSystem/) — Centralized tokens, reusable UI components, native Markdown renderer, and interactive Component Showcase
- [Synora/Features/](Synora/Features/) — Chat, Voice, Transcribe, Compare, Overview, Models, Providers, Runtimes, Sessions, Benchmarks, Orchestrate, Resources, Usage, Logs, Settings, MenuBar
- [Tests/SynoraTests/](Tests/SynoraTests/) — Automated Swift Testing suites (`114` tests across `16` suites)
- [docs/](docs/) — Architecture, security, privacy, testing, performance, distribution, implementation status, and 51 ADRs in [docs/adr/](docs/adr/)

## Documentation

- [Implementation Status](docs/implementation-status.md)
- [Architecture](docs/architecture.md), [Multimodal Architecture](docs/multimodal-architecture.md), & [51 ADRs](docs/adr/)
- [Runtime Management](docs/runtime-management.md) & [Provider Integration](docs/provider-integration.md)
- [Security & Threat Model](docs/security.md) & [Privacy](docs/privacy.md)
- [Design System](docs/design-system.md)
- [Testing](docs/testing.md), [Performance](docs/performance.md), & [Distribution](docs/distribution.md)
- [Persistent Agent Contract (AGENTS.md)](AGENTS.md)

## License

MIT License for original Synora source code — see [LICENSE](LICENSE). External inference runtimes (such as Ollama) and downloaded model weights remain subject to their respective licenses.
