# AGENTS.md — Persistent Coding Agent Instructions for Synora

> **Every model. Every modality. One workspace. Your control.**

This file is a living engineering contract for all coding agents and contributors working in the `synora` repository.

## Mandatory Pre-Work Protocol

Before making any code, documentation, or architectural change, you MUST:

1. **Read this file (`AGENTS.md`) completely.**
2. **Read relevant architecture documentation:**
   - [docs/architecture.md](docs/architecture.md)
   - [docs/implementation-status.md](docs/implementation-status.md)
   - [docs/design-system.md](docs/design-system.md)
   - [docs/security.md](docs/security.md)
   - [docs/privacy.md](docs/privacy.md)
   - [docs/runtime-management.md](docs/runtime-management.md)
   - [docs/provider-integration.md](docs/provider-integration.md)
   - [docs/testing.md](docs/testing.md)
3. **Read applicable Architecture Decision Records** in [docs/adr/](docs/adr/).
4. **Inspect existing implementations** before introducing new types, services, views, or helpers.

## Mandatory Architectural & Product Rules

5. **Follow established conventions:** Swift 6 strict concurrency, `@Observable` + `@MainActor` for UI state, actors/Sendable value types for services and domain models, native Apple frameworks first, zero unnecessary third-party dependencies.
6. **Preserve provider abstraction boundaries:**
   - Conversational UI and services MUST communicate through capability-based protocols (`InferenceProvider`, `ModelCatalogProvider`, `SpeechRecognitionProvider`, `SpeechSynthesisProvider`, `OpticalCharacterRecognitionProvider`, `ModelArtifactManager`, `ResourceScheduler`) and normalized `InferenceEvent` streams—never directly with Ollama, OpenAI, Anthropic, Gemini, or whisper.cpp wire DTOs.
   - Cloud providers and native OS services MUST NOT implement `RuntimeManager` or local process lifecycle interfaces.
   - Every model MUST carry a stable provider-qualified identity (`ModelID`) and explicit modality/capability metadata.
7. **Preserve runtime lifecycle ownership boundaries:**
   - Explicitly distinguish Synora-managed processes from externally managed runtimes.
   - NEVER silently terminate externally managed runtimes or use broad `killall`/`pkill` commands.
   - Default managed local runtimes and the opt-in local proxy to loopback (`127.0.0.1`) binding only.
   - Pass subprocess arguments via structured `Process.arguments` arrays—never shell string interpolation.
   - **Mandatory Lifecycle & Termination Contract (ADR-0041–ADR-0050):** Every new runtime, provider, inference engine, background worker, audio service, proxy, monitoring service, or resource-owning feature must define its startup, ownership, cancellation, shutdown, and cleanup behavior before being integrated into Synora. No feature is complete until its application termination behavior has been implemented and tested. Quitting Synora (`⌘Q`, App menu Quit, Dock Quit) MUST stop and release all Synora-owned resources cleanly without leaving persistent background inference daemons running.
8. **Preserve local-first and privacy-first principles across ALL modalities:**
   - Core local workflows (text, dictation, local OCR, native TTS, local vision, offline RAG) must work offline without accounts, telemetry, Docker, or a backend.
   - NEVER silently activate the microphone or screen capture, NEVER persist raw microphone audio by default, and NEVER silently transmit local text, audio, transcripts, screenshots, images, or documents to cloud providers. Enforce explicit user consent on local-to-cloud transitions.
   - Strict Local-Only Mode MUST block cloud inference, cloud STT/TTS, cloud model discovery, and remote manifest checks unconditionally.
   - Store API credentials ONLY in macOS Keychain (`CredentialStore`), NEVER in UserDefaults, SQLite, logs, exports, MCP child environments, or source code.
   - Strip EXIF/GPS metadata from cloud-bound images by default.
   - Treat model outputs, OCR text, document excerpts, and speech transcripts as untrusted text—never execute HTML, JavaScript, or shell commands automatically.
   - Enforce ADR-0023 explicit user approval and directory sandboxing for any tool or MCP execution.
9. **Reuse existing UI components:** Inspect [Synora/DesignSystem/SynoraComponents.swift](Synora/DesignSystem/SynoraComponents.swift) and [Synora/DesignSystem/SynoraTokens.swift](Synora/DesignSystem/SynoraTokens.swift) before building UI.
10. **Avoid duplicate design systems:** Do not introduce feature-specific button styles, card chrome, ad-hoc color palettes, or inconsistent spacing.
11. **Maintain consistent UI primitives:** Use centralized buttons, headers, metric cards, status badges, empty/error states, confirmation dialogs, typography, and semantic colors. Only expose UI controls for actually implemented features.
12. **Preserve persistence compatibility:** Use versioned SQLite migrations (`PRAGMA user_version`) in `SQLiteDatabase`. Never break existing user databases without a backward-compatible migration step and migration test.
13. **Keep documentation accurate:** Update [docs/implementation-status.md](docs/implementation-status.md) and relevant docs whenever behavior changes. Clearly distinguish *Implemented*, *Verified*, *Partially implemented*, *Planned*, *Blocked*, and *Unsupported*.
14. **Maintain ADRs as living contracts:** Create a new sequential ADR in `docs/adr/` or supersede an existing ADR when making material architectural changes. Never silently rewrite historical ADRs.
15. **Update tests when behavior changes:** Add or update unit/state tests in `Tests/SynoraTests/` using mocked HTTP/process abstractions (never download multi-GB models or run billable cloud API tests without authorization).
16. **Run tests before completing work:** Execute `swift build` and `swift test` and resolve all compiler warnings/errors and test failures.
17. **Avoid unnecessary dependencies:** Prefer Foundation, SwiftUI, Observation, Swift Charts, SQLite3, Security (Keychain), Darwin/Mach/libproc. Audit license and maintenance status before proposing any external package.
18. **Avoid unrelated refactoring:** Keep changes focused, small, and reviewable. Never silently remove existing functionality.
19. **Never fabricate facts:** Never fabricate test results, benchmarks, live token counts, GPU metrics, rollback guarantees, or implementation status. Distinguish measured, provider-reported, estimated, and unavailable values.
20. **Report honestly:** Explicitly document limitations, assumptions, blockers, unverified integrations, and incomplete functionality in your final summary and in [docs/implementation-status.md](docs/implementation-status.md).

## Key Commands

- Build: `swift build`
- Run test suite: `swift test`
- Build native `.app` bundle: `./scripts/build-app.sh`
- Inspect status: [docs/implementation-status.md](docs/implementation-status.md)
