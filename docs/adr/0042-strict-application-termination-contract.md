# ADR-0042: Strict Application Termination Contract

- **Status:** Accepted (Supersedes `keepRunningOnQuit` in [ADR-0005](0005-process-ownership-and-runtime-lifecycle-management.md))
- **Date:** 2026-12-29

## Context
ADR-0005 originally permitted a `keepRunningOnQuit` option that left Synora-managed Ollama servers running after Synora exited. In practice, leaving application-owned inference servers alive after `⌘Q` causes unexpected memory retention, orphaned model runners, and user confusion over which process owns local ports and RAM.

## Decision
**Quitting Synora (`⌘Q`, Application Menu Quit, Dock Quit, or system termination) MUST stop and release all Synora-owned inference workloads, managed runtime services, subprocesses, background workers, proxies, audio engines, timers, and active network streams.**
- Remove the `keepRunningOnQuit` mode from active runtime lifecycle behavior. Any persisted legacy `.keepRunningOnQuit` preference decodes cleanly for backward compatibility but maps strictly to stopping all managed resources on quit.
- No hidden background mode or permanent inference daemon may override complete shutdown by default.
- Optional confirmation before quitting applies ONLY when an active operation could lose significant work (and can be bypassed or confirmed within bounded interaction); normal idle quit proceeds immediately with zero friction.
- Externally owned runtimes (`externalAttachOnly`) are NOT terminated on quit (see [ADR-0049](0049-external-runtime-attachment-boundaries.md)).

## Alternatives Considered
1. **Keep `keepRunningOnQuit` as an advanced toggle:** Rejected per the strict application-owned lifecycle contract; users who want a permanent system-level server can run Ollama externally and attach in read-only mode.

## Consequences
- Guaranteed predictable behavior: quitting Synora releases all Synora-owned inference processes and listening sockets.
- Clear separation between Synora-managed runtimes (stopped on quit) and external runtimes (left untouched and explicitly labeled).
