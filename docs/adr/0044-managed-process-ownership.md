# ADR-0044: Managed Process Ownership and Identity Verification

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Operating systems reuse numeric process identifiers (PIDs) quickly after processes exit. Relying solely on a PID or executable name risks signaling an unrelated user or system process during shutdown or crash recovery.

## Decision
Implement `ManagedProcessRegistry` backed by public macOS `libproc` inspection (`ProcessIdentityInspector` using `proc_pidinfo(..., PROC_PIDTBSDINFO, ...)` and `proc_pidpath`):
- Every Synora-launched subprocess (`Ollama`, `llama.cpp`, `MLX`, `whisper-cli`, `brew` installer, stdio MCP child) is recorded as a `ManagedProcessRecord` containing:
  - `resourceID`, `resourceType`, `providerID`, `runtimeID`
  - `pid` (`Int32`)
  - `startTimeSec` (`UInt64`) and `startTimeUsec` (`UInt64`) from `proc_bsdinfo.pbi_start_tvsec` / `pbi_start_tvusec`
  - `executablePath` (canonical path from `proc_pidpath` or launch path)
  - `ownershipToken` (`UUID` unique per launch)
  - `parentPID` (Synora's PID at launch)
  - `startedAt`, `state`, and `listeningPort` (optional)
- Before ANY termination signal (`SIGTERM` or `SIGKILL`), `ManagedProcessRegistry` re-inspects the live OS process and verifies that BOTH:
  1. Process creation timestamp (`pbi_start_tvsec`, `pbi_start_tvusec`) matches the recorded launch timestamp, AND
  2. Executable path matches (when available from `proc_pidpath`).
- If identity verification fails (PID already exited or reused by another process), Synora refuses to signal the PID and cleans up its stale record.
- Never use `pkill` or `killall` under any normal lifecycle or shutdown path.

## Alternatives Considered
1. **PID-only tracking:** Rejected due to PID reuse vulnerability, especially across crash recovery.
2. **Process-name matching:** Rejected because external Ollama/llama.cpp instances share the same executable name.

## Consequences
- Safe, verifiable signaling of Synora-owned processes only.
- Fully testable via the `ProcessInspecting` protocol in deterministic unit tests and real POSIX fixture subprocesses.
