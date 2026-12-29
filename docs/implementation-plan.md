# Synora Implementation Plan

**Created:** 2026-12-29  
**Environment Verified:** macOS 27.3.1 (Apple Silicon `arm64`, 16 GiB unified memory, ~286 GiB free disk), Xcode 27.3, Swift 6.4.4, macOS SDK 27.3. Ollama not installed locally (mocked HTTP/process tests used for verification; real-runtime integration tests isolated).

## Architecture Summary

Synora is structured as a zero-dependency native Swift 6 / SwiftUI macOS application (minimum deployment target macOS 14) packaged via Swift Package Manager (`Package.swift`) with an app-bundle build script (`scripts/build-app.sh`):

- **`SynoraCore` (Library Target):** All domain models, networking, SQLite persistence, Keychain security, provider adapters, Ollama runtime management, observability/resource/usage/routing services, centralized design system, and SwiftUI features.
- **`Synora` (Executable Target):** `@main struct SynoraApp: App` hosting the main `WindowGroup`, native `MenuBarExtra`, and macOS `Settings` scene.
- **`SynoraTests` (Test Target):** Automated Swift Testing suites using mocked `HTTPClientProtocol`, `ProcessLauncher`, and `InMemoryCredentialStore`.

## Phased Delivery Scope

### Phase 1 — Native Local AI MVP (Full Implementation)
1. **Core Domain & Infrastructure:** Provider-qualified identities, normalized `InferenceEvent` stream, `SQLiteDatabase` with versioned schema migrations (`v1` -> `v2`), `PreferencesStore`, `KeychainCredentialStore`, `InputValidator`, `RedactingLogger`, `TokenEstimator`.
2. **Ollama Runtime Management:** Dynamic binary & server discovery (PATH, `/opt/homebrew/bin/ollama`, `/usr/local/bin/ollama`, `/Applications/Ollama.app`, custom path), managed subprocess lifecycle with `Process`, port-conflict detection, attach-only mode for external runtimes, health checks, environment variable configuration (`OLLAMA_HOST`, `OLLAMA_MAX_LOADED_MODELS`, `OLLAMA_NUM_PARALLEL`, `OLLAMA_KEEP_ALIVE`, `OLLAMA_CONTEXT_LENGTH`), crash recovery, configurable shutdown policy, and runtime log capture.
3. **Local Model Management:** `/api/tags`, `/api/ps`, `/api/show`, `/api/pull` (streaming progress & cancellation), `/api/delete` (confirmation required), load/unload (`keep_alive`), refresh with before/after digest comparison, and eligible-model batch refresh.
4. **Native Chat Workspace & Persistence:** Multi-conversation SQLite persistence, temporary non-persisted chats, streaming responses with batched UI updates, stop generation, regenerate, edit with branch or confirmed truncation, Markdown + syntax-highlighted copyable code blocks + collapsible reasoning blocks, context budget estimation & explicit trimming, generation presets, Markdown/JSON export.
5. **Resource Monitoring & Inference Inspector:** Public Mach (`host_statistics64`, `host_cpu_load_info`), `sysctl` (memory, swap, pressure, hardware profile), `libproc` (runtime & runner process CPU/memory), disk availability, adaptive polling, bounded history, Swift Charts visualizations, conservative 16 GB policy profile with hysteresis/cooldown, and collapsible chat inference inspector.
6. **Native MenuBarExtra & Design System:** Centralized tokens & reusable components, consistent light/dark native macOS UI, MenuBarExtra quick controls.

### Phase 2 & 3 Foundations — Hybrid & Multi-Provider Workspace (Full Implementation)
1. **Cloud Adapters:** OpenAI-compatible adapter (OpenAI, OpenRouter, custom endpoints), native Anthropic Messages API adapter, native Google Gemini adapter—all emitting normalized `InferenceEvent` streams with SSE parsing and partial-chunk resilience.
2. **Security & Privacy:** Keychain-only BYOK credential storage, TLS/endpoint validation, strict Local-Only Mode, explicit Local-to-Cloud transfer authorization modal when switching a local conversation to a cloud provider.
3. **Unified Catalog & Model Selector:** Searchable popover grouped by Local/Cloud and provider, favorites, recents, capability/provider filters, pricing/context/status indicators.
4. **Usage Accounting & Routing:** SQLite usage records, `Decimal` cost arithmetic with versioned pricing metadata, daily/monthly/provider/model summaries, budget warnings, JSON/CSV export, and opt-in `ModelRouter` with transparent decision explanations.

### Phase 4 & 5 Deferred Items (Documented Honestly as Planned)
- Optional local HTTP inference proxy for external client tracking.
- Additional local runtimes (MLX, llama.cpp).
- Multimodal attachments, local RAG, MCP/tool-calling agent workflows (capability-based permission boundaries documented in ADR-0023).

## Verification Plan
- `swift build` clean compilation under Swift 6 strict concurrency.
- `swift test` passing all suites across runtime, models, streaming inference, persistence/migrations, resource policies, security/accounting, and UI ViewModel states.
- `./scripts/build-app.sh` producing a valid `build/Synora.app` bundle.
- Audit of security boundaries, memory/polling footprint, UI component reuse, and documentation honesty.
