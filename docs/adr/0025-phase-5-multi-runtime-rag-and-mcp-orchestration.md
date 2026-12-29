# ADR-0025: Phase 5 Multi-Runtime, Multimodal, Local RAG, and Permission-Bounded MCP Orchestration

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Phase 5 expands Synora from a single-local-runtime chat and observability workspace into an intelligent local-first orchestration environment supporting additional native Apple Silicon runtimes (`llama.cpp`, `MLX`), image attachments, local document RAG, opt-in smart routing, and permission-bounded tools / Model Context Protocol (MCP) servers—while preserving zero third-party dependencies, strict privacy, and ADR-0023 safety boundaries.

## Decision
1. **Additional Native Local Runtimes (`llama.cpp` and `MLX`):**
   - Extend `ProviderKind` with `.llamaCpp` (`127.0.0.1:8080/v1`) and `.mlx` (`127.0.0.1:8081/v1`).
   - Implement `LocalOpenAIRuntimeManager` conforming to `RuntimeManager` (ADR-0004) with structured `Process.arguments`, loopback-only defaults, binary discovery, external attach-only detection, and clean ownership boundaries.
   - Reuse `OpenAICompatibleProvider` for streaming inference over loopback HTTP.
2. **Multimodal Image Attachments:**
   - Represent validated image attachments (`MessageAttachment`, PNG/JPEG/WebP/GIF, capped at 10 MB per image) in `ChatMessage` and `InferenceMessage`.
   - Persist attachment metadata/payloads in `messages.attachments_json` via SQLite migration `v3 -> v4`.
   - Encode image attachments natively across Ollama (`images`), OpenAI-compatible (`image_url` data URI), Anthropic (`image` base64 source block), and Gemini (`inlineData`), with modality-compatibility warnings when targeting text-only models.
3. **Local RAG Knowledge Base (`LocalKnowledgeBaseService`):**
   - Store ingested local text/code/Markdown documents and chunks in SQLite `v4` (`kb_documents`, `kb_chunks`).
   - Provide zero-dependency offline BM25 lexical retrieval by default and optional cosine-similarity vector retrieval using Ollama's official `POST /api/embed` endpoint, explicitly labeled by retrieval provenance.
4. **Permission-Bounded Tools & Native STDIO MCP Client (`ToolPermissionEngine`, `MCPStdioClient`):**
   - Enforce ADR-0023 in code: no unrestricted shell execution, no arbitrary filesystem writes, and strict Keychain isolation (credentials are never injected into tool arguments or MCP child environments).
   - Every tool invocation requires explicit user approval (`pending` -> `approved`/`denied`) or a session-scoped read-only grant, with a full audit log.
   - Implement JSON-RPC 2.0 over stdio (`initialize`, `tools/list`, `tools/call`) via `ProcessLauncher` for user-configured local MCP servers.

## Alternatives Considered
1. **Embedding a Python runtime or third-party vector DB inside Synora:** Rejected to preserve native lightweight footprint (< 100 MB idle target) and zero external runtime dependencies.
2. **Auto-executing model-proposed tool calls without approval:** Rejected as an unacceptable prompt-injection and security risk (ADR-0023).

## Consequences
- `SQLiteDatabase.currentSchemaVersion` increments from `3` to `4` with full backward compatibility from `v1`/`v2`/`v3`.
- Users gain multi-runtime Apple Silicon flexibility, multimodal chat, offline document RAG, and safe MCP/tool extensibility under explicit user control.

## Implementation Implications
- `Synora/Runtime/LocalOpenAI/LocalOpenAIRuntimeManager.swift`
- `Synora/Services/KnowledgeBase/LocalKnowledgeBaseService.swift`
- `Synora/Services/Tools/ToolPermissionEngine.swift` & `Synora/Services/Tools/MCPStdioClient.swift`
- `Synora/Features/Orchestrate/OrchestrateView.swift`
