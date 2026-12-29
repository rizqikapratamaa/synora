# ADR-0005: Process Ownership and Runtime Lifecycle Management

- **Status:** Accepted (Quit shutdown policy superseded by [ADR-0042](0042-strict-application-termination-contract.md); process identity & escalation extended by [ADR-0044](0044-managed-process-ownership.md)–[ADR-0046](0046-graceful-shutdown-and-escalation.md))
- **Date:** 2026-12-29

## Context
Users may already run Ollama via `Ollama.app`, Homebrew `brew services`, or a terminal session. Naively launching a second server causes port conflicts, and blindly killing `ollama` processes can destroy unrelated work.

## Decision
Explicitly track process ownership (`managedBySynora`, `externalAttachOnly`, `none`). Before spawning a managed server via `Foundation.Process`, probe the configured loopback endpoint (`127.0.0.1:11434` by default). If a healthy server already responds, attach safely in read-only lifecycle mode (`externalAttachOnly`) and refuse to silently terminate it. Only terminate processes spawned and owned by Synora (validated by PID and ownership state), with a configurable quit shutdown policy (`stopManagedRuntime`, `keepRunning`, `askBeforeQuitting`).

## Alternatives Considered
1. **Always run `pkill ollama` before starting:** Rejected as unsafe and destructive to externally managed services.
2. **Never manage Ollama lifecycle:** Rejected because managing startup, env vars, logs, and clean shutdown is core to Synora's value proposition.

## Consequences
- Zero accidental termination of external processes and prevention of duplicate instances.
- Users running external Ollama get full chat, model management, and monitoring in attach-only mode, with clear messaging when restart-only env settings cannot be applied to external servers.

## Implementation Implications
- `ProcessLauncher` protocol abstracts `Foundation.Process` for deterministic unit tests.
- All arguments pass via `Process.arguments` arrays; no shell interpolation.
- Environment variables (`OLLAMA_HOST`, `OLLAMA_MAX_LOADED_MODELS`, `OLLAMA_NUM_PARALLEL`, `OLLAMA_KEEP_ALIVE`, `OLLAMA_CONTEXT_LENGTH`) are applied only to Synora-managed launches.
