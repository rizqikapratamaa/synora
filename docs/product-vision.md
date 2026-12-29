# Synora Product Vision

**Synora** — *Intelligence, in sync. Every model. One workspace.*

## Mission
Synora is an open-source, native macOS AI workspace unifying local and cloud AI models in a single lightweight application with real-time inference observability, resource management, and privacy-first orchestration.

## Four Pillars

1. **Chat** — Fast, native conversational interface supporting local and cloud models, streaming responses, reasoning traces, Markdown/code rendering, branching/editing, temporary chats, context budget control, and generation presets.
2. **Manage** — Lifecycle management for local runtimes (starting with native Ollama), installed and loaded local models, provider credentials (BYOK via macOS Keychain), and unified model catalogs.
3. **Observe** — Honest, provenance-labeled observability across Apple Silicon unified memory, memory pressure, swap, CPU, runtime/runner processes, per-message inference telemetry (TTFT, throughput, load duration), active Synora sessions, and cloud API token/cost accounting.
4. **Orchestrate** — Privacy-aware routing, strict Local-Only Mode, explicit local-to-cloud transfer authorization, conservative memory policies for 16 GB Apple Silicon machines, and future capability-bounded agentic workflows.

## Non-Goals
- Not an Electron or browser wrapper around Open WebUI.
- Not a Docker-dependent local runtime.
- Not a centralized SaaS platform requiring accounts, telemetry, or Synora-hosted backends.
- Not an unrestricted autonomous agent.
