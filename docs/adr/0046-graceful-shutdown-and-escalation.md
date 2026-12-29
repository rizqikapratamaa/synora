# ADR-0046: Graceful Shutdown Sequence and Bounded Escalation

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Shutdown must be thorough enough to preserve user conversations, stop audio hardware, close sockets, and release owned runtimes, yet strictly bounded so a hung subprocess or stalled network request never blocks macOS termination indefinitely.

## Decision
Implement an idempotent, ordered **8-stage shutdown sequence** in `ApplicationLifecycleCoordinator`:
1. **Stage 1 — Enter Shutdown Mode:** Transition lifecycle state to `.terminating`; reject all new inference requests, downloads, audio recordings, and runtime launches; disable crash auto-restart in `OllamaRuntimeManager`.
2. **Stage 2 — Cancel Active Operations:** Cancel active chat/compare/voice/benchmark/download/OCR tasks via structured concurrency and cancel active `URLSession` requests.
3. **Stage 3 — Persist Application State:** Flush active partial responses marked `.cancelled` (never `.completed`), save conversations/settings/usage, and execute `PRAGMA wal_checkpoint(TRUNCATE);` on `SQLiteDatabase`.
4. **Stage 4 — Release Inference Resources:** Release scheduler slots, speech artifact loaded markers, and temporary buffers; perform bounded non-blocking model unload only when fast/safe (never stall waiting for unload when the owned runtime is about to terminate).
5. **Stage 5 — Stop Managed Services:** Stop dependent services first (local proxy, MCP/whisper workers), then owned runtimes (`llama.cpp`, `MLX`, `Ollama`) and verified descendants.
   - Escalation policy per owned process: `SIGTERM` → bounded graceful wait (default 5.0 s max per policy, polling every 50 ms so normal processes exit in ~10–200 ms) → re-verify process identity `(pid, startTime, executablePath)` → `SIGKILL` ONLY if still alive and confirmed owned → verify exit.
6. **Stage 6 — Release Native Resources:** Stop `AVAudioEngine`, remove mic taps, delete unsaved temp mic WAV files, stop `AVSpeechSynthesizer`, cancel monitoring/polling tasks and notification observers, close listening sockets.
7. **Stage 7 — Verify Cleanup:** Confirm zero owned processes remain alive, zero owned listening ports remain bound, database flushed, and capture a structured `ShutdownReport` recording duration and any failures.
8. **Stage 8 — Terminate Application:** Complete within the overall deadline (default 10.0 s) and invoke `NSApp.reply(toApplicationShouldTerminate: true)`.

## Alternatives Considered
1. **Immediate `SIGKILL` on all managed processes:** Rejected because abrupt termination can corrupt runtime state or skip clean socket/buffer release.
2. **Unbounded wait for graceful exit:** Rejected because a wedged process would block macOS quit or logout.

## Consequences
- Normal shutdown completes well within the 1–3 s target (typically < 250 ms when idle or with responsive runtimes).
- Unresponsive owned processes are safely escalated within bounded timeouts while unverified PIDs are never touched.
