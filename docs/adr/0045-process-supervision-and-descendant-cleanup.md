# ADR-0045: Process Supervision and Descendant Cleanup

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Local inference runtimes such as `ollama serve` spawn child model-runner subprocesses (e.g., `ollama runner`) that hold multi-gigabyte unified memory allocations. Terminating the parent server process on macOS does not guarantee that every child process exits immediately, and orphaned runners can linger in memory.

## Decision
Implement explicit parent-child descendant inspection and cleanup in `ProcessIdentityInspector` and `ManagedProcessRegistry`:
- Use public macOS `libproc` (`proc_listchildpids` with fallback parent-PID scan via `proc_listallpids` + `proc_bsdinfo.pbi_ppid`) to snapshot verified child/descendant PIDs (with each descendant's `startTimeSec`/`startTimeUsec` and `executablePath`) BEFORE terminating the parent managed runtime.
- Never blindly signal an unverified process group (`killpg`) unless group isolation is explicitly established; instead, verify each descendant individually by `(pid, ppid-lineage, startTime, executablePath)`.
- During shutdown:
  1. Snapshot verified descendants of each Synora-owned runtime before signaling the parent.
  2. Gracefully stop the parent runtime (`SIGTERM`) so the runtime can cleanly shut down its own runners first.
  3. After the parent exits (or reaches its graceful wait window), inspect every snapshotted descendant. Any verified descendant still alive receives `SIGTERM`, waits briefly, re-verifies identity, and escalates to `SIGKILL` only if still confirmed as that exact owned descendant.
- Do not allow managed runtimes to daemonize outside Synora's supervision (never run `brew services start` or detached `launchctl` jobs for managed runtimes).

## Alternatives Considered
1. **Unconditional `killpg`:** Rejected unless isolated process groups are guaranteed, as signaling a shared process group can terminate Synora itself or unrelated helpers.
2. **Permanent external launchd helper daemon:** Rejected per [ADR-0047](0047-crash-recovery-and-orphaned-process-cleanup.md) and the no-permanent-background-services mandate.

## Consequences
- Owned model runners and child workers are verified exited on shutdown without risking unrelated OS processes.
- Descendant cleanup is verified deterministically with real parent→child POSIX fixture subprocesses in `LifecycleShutdownTests`.
