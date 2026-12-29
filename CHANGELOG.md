# Changelog

All notable changes to **Synora** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Synora logo (`assets/`), shown in the README and used as the macOS app icon.
- Workspace redesign, Phase 2 (ADR-0051): sidebar with four collapsible groups, separate searchable chat history grouped by date, a status footer covering every runtime, Local-Only Mode in the sidebar, chat title and actions in the window toolbar, a Command Palette (⌘K) and a Go menu.
- Workspace redesign, Phase 3 (ADR-0051): rebuilt chat transcript, floating composer that grows with its text, keyboard-friendly model selector, generation settings and inspector. The transcript follows a reply until you scroll up, and streamed text no longer redraws the message list.
- Workspace redesign, Phase 4 (ADR-0051): rebuilt Voice around a ring that shows real microphone levels, Transcribe with a built-in player, elapsed time and click-to-play timestamps, and Compare with two columns, one shared composer and metrics on matching rows.
- Voice now asks before it sends recordings to a cloud speech engine, once per visit (ADR-0037).
- Chat dictation now asks before it sends recordings to a cloud speech engine, once per chat until Synora quits (ADR-0037).
- Changing the speech engine while you talk no longer redirects that recording. Dictation and Voice use the engine they started with.
- Recordings that reach the 5-minute limit are now transcribed instead of lost, and their temporary file is deleted. Quitting during transcription deletes it too.
- Fixed a freeze when a message contained a line starting with `#` that is not a heading, such as `#hashtag`, or while a heading was still arriving.
- Fixed a stopped comparison writing its last text into the next one.
- Workspace redesign, Phase 1 (ADR-0051): new palette with Increase Contrast variants, motion system with Reduce Motion support, restyled shared components, and an expanded Component Showcase.
- Native macOS SwiftUI application (`Synora`) with `WindowGroup`, `MenuBarExtra`, and `Settings` scenes (macOS 14+ deployment target, Apple Silicon prioritized).
- Provider-agnostic inference architecture (`InferenceProvider`, `ModelCatalogProvider`, `ProviderRegistry`, normalized `InferenceEvent` streams).
- Native Ollama runtime manager (`OllamaRuntimeManager`) with dynamic installation discovery, managed subprocess lifecycle, attach-only external server mode, health monitoring, configurable environment variables, crash recovery, and configurable shutdown policies.
- Local model management (`ModelManagementService`) with installed/loaded model inspection, streaming pull progress and cancellation, digest-diff refresh, batch refresh for eligible models, load/unload, and confirmed deletion.
- Cloud provider adapters: OpenAI-compatible (OpenAI, OpenRouter, custom endpoints), native Anthropic Messages API, and native Google Gemini API.
- Native Chat workspace with multi-conversation SQLite persistence (`PRAGMA user_version` migrations), temporary chats, streaming responses, stop/regenerate/edit-or-branch, Markdown/code/reasoning rendering, context budget management, generation presets, and Markdown/JSON export.
- Unified searchable model selector with local/cloud grouping, favorites, recents, capability filters, and explicit local-to-cloud transfer authorization.
- Native macOS resource monitor using public Mach, `sysctl`, and `libproc` APIs with unified memory awareness, adaptive polling, bounded history, Swift Charts visualizations, and conservative 16 GB Apple Silicon resource policy engine.
- Collapsible chat Inference Inspector and Inference Session Tracker for Synora-originated requests.
- Keychain-backed BYOK credential storage (`KeychainCredentialStore`), strict Local-Only Mode, endpoint/path/input validation, and redacting bounded log store.
- Cloud token usage and `Decimal` estimated cost accounting (`UsageAccountingService`) with budget warnings and JSON/CSV export.
- Opt-in `ModelRouter` with transparent routing explanations.
- Centralized Design System (`SynoraTokens`, `SynoraComponents`, `MarkdownRenderer`, `ComponentShowcaseView`).
- Automated Swift Testing test suite (`SynoraTests`), GitHub Actions CI workflow, 24 Architecture Decision Records, and comprehensive open-source documentation.
- Phase 4 observability features: opt-in loopback `Network.framework` local inference proxy (`LocalInferenceProxy`), repeatable inference benchmarking persisted in SQLite `v3` (`BenchmarkService`, `BenchmarksView`), concurrent side-by-side model comparison (`CompareViewModel`, `CompareView`), opt-in metadata-only OCI manifest update checks (`OllamaRegistryCheckService`), Homebrew Ollama installer/uninstaller (`OllamaInstaller`), and curated hardware-aware Local Model Catalog (`LocalModelCatalog`).
- Phase 5 orchestration features: native `llama.cpp` (`llama-server`) and `MLX` (`mlx_lm.server`) runtime managers (`LocalOpenAIRuntimeManager`), end-to-end multimodal image attachments across Ollama/OpenAI/Anthropic/Gemini persisted in SQLite `v4`, offline-capable Local RAG Knowledge Base (`LocalKnowledgeBaseService` with BM25 + optional Ollama `/api/embed`), ADR-0023 capability-bounded `ToolPermissionEngine` with safe read-only built-in tools and audit trail, native stdio `MCPStdioClient`, and the new `Orchestrate` workspace view (`OrchestrateView`).
- Multimodal Voice, Vision, Audio & Document Extension (ADRs `0026`–`0040`): capability-based multimodal provider protocols (`SpeechRecognitionProvider`, `SpeechSynthesisProvider`, `OpticalCharacterRecognitionProvider`, `ModelArtifactManager`, `ResourceScheduler`), SQLite `v5` typed `MessageContentPart` + external reference-counted `AttachmentStore` + non-token `MultimodalUsageRecord`, native `AVAudioEngine` capture & energy VAD, multilingual `AppleSpeechRecognitionProvider`, `WhisperCppSpeechProvider` + `SpeechModelArtifactManager`, BYOK `OpenAISpeechProvider`, native `AVSpeechSynthesizer` read-aloud, half-duplex `VoiceSessionCoordinator` & `VoiceModeView`, dedicated `TranscribeView` (TXT/Markdown/SRT/WebVTT/JSON export), `ImageProcessingService` (magic-byte validation, orientation, resizing, EXIF stripping, clipboard paste), `NativeOCRService` (Apple Vision), incremental `PDFKit` `DocumentUnderstandingService`, dynamic Ollama `/api/show` vision capability discovery, and `MultimodalResourceScheduler`.
- Strict Application-Owned Resource Lifecycle & Complete Shutdown (ADRs `0041`–`0050`): centralized `ApplicationLifecycleCoordinator` (idempotent 8-stage bounded shutdown & manual **Stop All Managed Resources**), `ManagedProcessRegistry` & `ProcessIdentityInspector` (`libproc` creation-timestamp & executable-path ownership verification, descendant runner cleanup, `SIGTERM` → verified `SIGKILL` escalation, best-effort crash-orphan recovery on launch with zero permanent daemons), native AppKit deferred asynchronous termination (`applicationShouldTerminate` → `.terminateLater` + lightweight status HUD > 300ms, window close stays in menu bar), SQLite WAL shutdown flush (`PRAGMA wal_checkpoint(TRUNCATE)`), Resource Ownership Dashboard in `ResourcesView`, explicit External Runtime Migration workflow in `RuntimesView`, superseding `keepRunningOnQuit`, and `LifecycleShutdownTests` covering deterministic mocks, real macOS POSIX fixture subprocesses, and opt-in live Ollama verification.
