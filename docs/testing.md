# Testing Strategy

## Philosophy
All default tests run deterministically via `swift test` using Swift Testing (`import Testing`), requiring:
- **Zero** external network calls.
- **Zero** multi-gigabyte model downloads.
- **Zero** billable cloud API calls.
- **Zero** live Ollama installation requirement (with real lightweight macOS POSIX fixtures `/bin/sleep` and `/bin/sh` used for kernel-level process identity, descendant, and escalation verification per ADR-0050).

## Test Suites (`Tests/SynoraTests/`)
1. `RuntimeManagementTests.swift` — Installation discovery, `/api/version` decoding, Homebrew installer/uninstaller safety, managed vs. external ownership, start/stop/restart state transitions, duplicate instance prevention, port conflict handling, unexpected termination recovery, and env var validation.
2. `ModelManagementTests.swift` — `/api/tags`, `/api/ps`, `/api/show` decoding, pre/post refresh digest comparison, eligible vs. custom model batch filtering, streaming `/api/pull` progress, cancellation, curated `LocalModelCatalog`, and unload/delete requests.
3. `InferenceStreamingTests.swift` — Ollama, OpenAI-compatible, Anthropic, and Gemini request encoding & response decoding; partial network chunk buffering for NDJSON and SSE; reasoning/thinking deltas; cancellation; HTTP 401/429/500/offline error mapping.
4. `ConversationPersistenceTests.swift` — SQLite CRUD, explicit `v1 -> v2 -> v3 -> v4 -> v5` migrations preserving existing data, search, branching/truncation, context token estimation & trimming, Markdown/JSON export.
5. `ResourceManagementTests.swift` — Live `SystemResourceMonitor` host discovery & bounded history, conservative 16 GB policy evaluation, sustained pressure hysteresis, cooldown enforcement, active inference request protection.
6. `SecurityAndUsageTests.swift` — `CredentialStore` CRUD, executable path/model name/port/endpoint URL validation, secret redaction in `RedactingLogger`, `Decimal` cost calculation accuracy, budget warnings, Local-Only Mode enforcement, local-to-cloud transfer authorization.
7. `UIStateTests.swift` — `ChatViewModel` streaming, cancellation, temporary conversation non-persistence, local-to-cloud confirmation gating, provider install/uninstall, Markdown parser.
8. `Phase4ObservabilityTests.swift` — `LocalInferenceProxy` HTTP parsing/streaming/backpressure/redaction, `BenchmarkService` SQLite v3 persistence & export, `CompareViewModel`, `OllamaRegistryCheckService` HEAD-only manifest checks.
9. `Phase5OrchestrationTests.swift` — `LocalOpenAIRuntimeManager` (`llama.cpp`/`MLX`), multimodal image encoding across providers + SQLite v4, `LocalKnowledgeBaseService` (BM25 + embeddings), `ToolPermissionEngine` (ADR-0023), `MCPStdioClient` JSON-RPC + scrubbed environment.
10. `MultimodalExtensionTests.swift` — `NativeAudioCaptureService` permission guard, `EnergyVoiceActivityDetector`, `VoiceSessionState` half-duplex transitions, `SpeechModelArtifactManager`, `WhisperCppSpeechProvider` JSON parsing & exporters, `ImageProcessingService` magic-byte/EXIF/resize, dynamic Ollama `/api/show` vision capability check, SQLite v5 `AttachmentStore`, `MultimodalResourceScheduler`.
11. `LifecycleShutdownTests.swift` — Strict application-owned lifecycle (ADR-0041–ADR-0050): cold lazy startup, legacy `keepRunningOnQuit` migration, idempotent concurrent 8-stage shutdown, mid-stream shutdown with partial `.cancelled` persistence + SQLite WAL checkpoint + Stage 1 work rejection, PID-reuse & invalid-metadata protection, external attach-only preservation & disclosure, manual **Stop All Managed Resources**, PLUS real macOS kernel verification using `/bin/sleep` and `/bin/sh` fixtures (`libproc` creation-timestamp verification, graceful `SIGTERM`, unresponsive `SIGKILL` escalation, parent→child descendant cleanup, crash-orphan recovery on relaunch, real `Network.framework` loopback port release, and opt-in live Ollama verification).
12. `DesignSystemTests.swift` — color contrast in Light, Dark and Increase Contrast, and distinct accent, local and cloud colors.
13. `NavigationShellTests.swift` — sidebar groups, chat history dates, status footer, Command Palette search, Local-Only filtering and cloud consent.
14. `ChatWorkspaceTests.swift` — streaming isolation, transcript follow state, model selector grouping and search, page ranges.
15. `VoiceTranscribeCompareTests.swift` — voice stage per state, ring lengths and Reduce Motion, speech engine models, transcription start, stop, restart and shutdown, Local-Only blocking, transcript search, comparison metrics and stopped runs.
16. `AudioPrivacyTests.swift` — cloud dictation consent, engine fixed at the start of a recording, Local-Only blocking, the time limit, and deletion of temporary recordings. Records to files of its own and never opens a microphone.

## Running Tests

```bash
# Default deterministic suite (113 default tests + 1 opt-in live Ollama test)
swift test

# Opt-in real-runtime Ollama lifecycle, runner cleanup & memory verification
# (Uses isolated port 127.0.0.1:19434; never touches external Ollama on 11434 or downloads models)
SYNORA_RUN_LIVE_OLLAMA_VERIFY=1 swift test --filter liveOllamaVerification
```
