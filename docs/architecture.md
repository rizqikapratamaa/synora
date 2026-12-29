# Synora Architecture

## Overview

Synora follows a modular, dependency-injected Swift 6 architecture split cleanly into layers inside `SynoraCore` (library) and `Synora` (macOS SwiftUI app entry point):

```
Synora/
├── App/               # @main SynoraApp, AppContainer dependency wiring
├── Core/
│   ├── Domain/        # Sendable value types, capabilities, metrics, events, errors
│   ├── Networking/    # HTTPClientProtocol, URLSession client, SSE/NDJSON line parser, RedactingLogger
│   ├── Persistence/   # Actor-isolated SQLiteDatabase (PRAGMA user_version migrations), PreferencesStore
│   ├── Security/      # KeychainCredentialStore, InputValidator
│   └── Utilities/     # Byte/duration/currency formatters, TokenEstimator
├── Providers/
│   ├── Abstractions/  # InferenceProvider, ModelCatalogProvider, ProviderRegistry
│   ├── Ollama/        # Native Ollama API adapter (/api/chat, /api/tags, /api/ps, /api/show, /api/pull, /api/delete)
│   ├── OpenAICompatible/ # OpenAI, OpenRouter, custom OpenAI-compatible SSE endpoints
│   ├── Anthropic/     # Native Anthropic Messages API SSE adapter (including thinking blocks)
│   └── Gemini/        # Native Google Gemini streamGenerateContent adapter
├── Runtime/
│   ├── Abstractions/  # RuntimeManager, ProcessLauncher
│   └── Ollama/        # OllamaDiscovery, OllamaRuntimeManager (managed + attach-only external)
├── Services/
│   ├── Conversations/ # ConversationRepository (SQLite), ContextManager
│   ├── ModelManagement/ # ModelManagementService (local + cloud catalog, pull/refresh/load/unload/delete)
│   ├── ResourceMonitoring/ # SystemResourceMonitor (Mach/sysctl/libproc), ResourcePolicyEngine
│   ├── SessionTracking/ # InferenceSessionTracker (active & historical Synora requests)
│   ├── UsageAccounting/ # UsageAccountingService (SQLite, Decimal costs, budgets, export)
│   ├── Routing/       # ModelRouter (manual default, local-only & transfer consent guardrails)
│   ├── Proxy/         # Opt-in loopback Network.framework LocalInferenceProxy (disabled by default)
│   ├── Benchmarking/  # Repeatable BenchmarkService persisted in SQLite v3
│   ├── KnowledgeBase/ # Local RAG (SQLite v4, offline BM25 + optional Ollama /api/embed)
│   ├── Lifecycle/     # ApplicationLifecycleCoordinator, ManagedProcessRegistry, ProcessIdentityInspector (ADR-0041–0050)
│   ├── Audio/         # NativeAudioCaptureService (AVAudioEngine), EnergyVoiceActivityDetector
│   ├── Speech/        # AppleSpeech, WhisperCpp, OpenAISpeech, SpeechModelArtifactManager, AVSpeechSynthesizer, VoiceSessionCoordinator
│   ├── Vision/        # ImageProcessingService, NativeOCRService (Apple Vision), DocumentUnderstandingService (PDFKit)
│   └── Tools/         # ADR-0023 ToolPermissionEngine + native JSON-RPC stdio MCPStdioClient
├── DesignSystem/      # SynoraTokens, SynoraMotion, SynoraComponents, MarkdownRenderer, MultimodalComponents, ComponentShowcaseView
└── Features/          # SwiftUI screens (Chat, Voice, Transcribe, Compare, Overview, Models, Providers, Runtimes, Sessions, Benchmarks, Orchestrate, Resources, Usage, Logs, Settings, MenuBar)
```

## Key Boundaries

1. **Inference vs. Runtime Lifecycle (ADR-0004):**
   - `InferenceProvider` handles prompt execution and streaming (`AsyncThrowingStream<InferenceEvent, Error>`).
   - `RuntimeManager` handles OS binary discovery, subprocess launching, ownership tracking, health probing, and environment variables. Cloud providers never implement `RuntimeManager`.
2. **Unified Identity (ADR-0008):**
   - Every model is identified by `ModelID(providerID:modelName:)`, preventing collisions across providers.
3. **Concurrency Model:**
   - UI ViewModels and `AppContainer` run on `@MainActor` with `@Observable`.
   - `SQLiteDatabase`, `OllamaRuntimeManager`, `InferenceSessionTracker`, `LogStore`, and `ProviderRegistry` use Swift `actor` isolation or immutable `Sendable` types.
   - Streaming requests bind cancellation cleanly to Swift `Task` cancellation.
4. **Persistence (ADR-0010, ADR-0027, ADR-0047):**
   - Native macOS `SQLite3` (`~/Library/Application Support/Synora/synora.sqlite`) with WAL journaling, `PRAGMA user_version` migrations (`v1 -> v2 -> v3 -> v4 -> v5`), and explicit Stage 3 shutdown `PRAGMA wal_checkpoint(TRUNCATE);`.
   - External reference-counted attachments under `~/Library/Application Support/Synora/Attachments/`.
   - Atomic process-ownership crash-recovery journal under `~/Library/Application Support/Synora/managed-processes.json` (no permanent background daemon).
   - Preferences stored in `UserDefaults`; secrets exclusively in macOS Keychain.
5. **Strict Application-Owned Lifecycle & Complete Shutdown (ADR-0041–ADR-0050):**
   - `ApplicationLifecycleCoordinator` governs lazy startup, Stage 1 work rejection during shutdown, idempotent 8-stage bounded termination (`applicationShouldTerminate` → `.terminateLater` → `reply(toApplicationShouldTerminate: true)`), and manual **Stop All Managed Resources**.
   - Closing windows (`⌘W`) keeps Synora alive in the menu bar (`applicationShouldTerminateAfterLastWindowClosed` returns `false`). Quitting (`⌘Q`, App menu, Dock Quit) stops and releases every Synora-owned runtime, runner, proxy, audio engine, and background task cleanly.
