# Synora Roadmap

Synora is developed incrementally across five phases. See [docs/implementation-status.md](implementation-status.md) for current verification state.

## Phase 1 — Native Local AI MVP
- Native SwiftUI app + `MenuBarExtra` + `Settings`.
- Ollama installation discovery, managed runtime lifecycle, external attach-only mode, health checks, logs, and shutdown policies.
- Installed and loaded local model management (pull with progress/cancel, refresh with digest comparison, batch refresh, load/unload, confirmed delete).
- Native streaming chat, SQLite persistence, temporary chats, Markdown/code/reasoning rendering, stop/regenerate/edit-or-branch, inference metrics, basic unified memory monitoring.

## Phase 2 — Hybrid Local and Cloud Workspace
- OpenAI-compatible inference adapter (OpenAI, OpenRouter, custom endpoints).
- macOS Keychain BYOK credential management and endpoint validation.
- Unified searchable local + cloud model selector.
- Explicit local-to-cloud conversation transfer authorization and strict Local-Only Mode.
- Local token and `Decimal` estimated cost accounting with budget warnings.

## Phase 3 — Multi-Provider AI Workspace
- Native Anthropic Messages API adapter (SSE + thinking blocks).
- Native Google Gemini API adapter.
- Dynamic model discovery, capability negotiation, generation presets, context management, conversation export (Markdown & JSON), and usage dashboards.

## Phase 4 — Advanced Resource Observability
- Collapsible Inference Inspector, bounded Swift Charts historical system metrics, conservative 16 GB Apple Silicon resource profile with hysteresis/cooldown and opt-in idle unloading.
- *Planned next:* Optional opt-in local HTTP inference proxy for external client visibility, inference benchmarking, side-by-side model comparison, verified remote manifest digest checks where natively supported.

## Phase 5 — Intelligent Orchestration
- *Planned:* Opt-in policy-driven model routing automation, additional local runtimes (MLX, `llama.cpp`), multimodal attachments, local RAG / embeddings, MCP integration, and capability-bounded agentic tool execution (per ADR-0023).
