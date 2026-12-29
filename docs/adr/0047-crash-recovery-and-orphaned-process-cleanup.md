# ADR-0047: Crash Recovery and Orphaned Process Cleanup

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Graceful termination cannot run during `SIGKILL`, Force Quit, kernel panics, or sudden power loss. If Synora crashes while owning a local runtime subprocess, that subprocess may survive as an orphan until the next launch or reboot.

## Decision
Implement a zero-daemon, best-effort crash recovery mechanism using persisted verified ownership records:
- `ManagedProcessRegistry` atomically persists active Synora-owned process records (`managed-processes.json`, written via `.atomic` replacement under `~/Library/Application Support/Synora/`) whenever an owned process starts or exits.
- Each persisted record stores `pid`, `startTimeSec`, `startTimeUsec`, `executablePath`, `ownershipToken`, `parentPID`, and `resourceType`.
- On subsequent Synora launch (`bootstrap()`), `ManagedProcessRegistry.recoverOrphanedProcessesOnLaunch()` inspects persisted records:
  - If a recorded PID no longer exists → prune stale record.
  - If a recorded PID exists, inspect live `proc_bsdinfo` creation timestamp and `proc_pidpath`.
  - **Only if** creation timestamp AND executable identity match the persisted Synora ownership record (and the original Synora `parentPID` is no longer alive) → classify as a confirmed Synora orphan, terminate cleanly (`SIGTERM` → re-verify → `SIGKILL` escalation), and log the recovery action.
  - If creation timestamp or executable path does NOT match (PID reused by an unrelated process) → NEVER signal the process; discard the stale record and log the mismatch.
- Do NOT install a permanently running background crash-recovery daemon; no background helper may linger after Synora terminates cleanly.

## Alternatives Considered
1. **Permanent `launchd` watchdog daemon:** Rejected because it violates Synora's zero-permanent-background-services principle.
2. **No crash recovery:** Rejected because crashed sessions would silently leak orphaned Ollama/llama-server processes on subsequent launches.

## Consequences
- Safe, verifiable orphan cleanup on relaunch with zero risk of killing unrelated processes via stale PIDs.
- Honest limitation: crash recovery runs on next launch (or OS reboot); cleanup is best-effort and cannot be guaranteed immediately at the instant of `SIGKILL` or power loss without a persistent daemon.
