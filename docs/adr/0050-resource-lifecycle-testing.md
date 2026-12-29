# ADR-0050: Deterministic Resource Lifecycle and Shutdown Testing

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Lifecycle and shutdown bugs—orphaned child processes, PID reuse mistakes, duplicate shutdown races, lost partial chat responses, unclosed loopback sockets—cannot be caught reliably by static inspection or purely mocked tests alone. At the same time, automated CI/unit tests must remain fast, deterministic, and never download multi-gigabyte models or inference engines.

## Decision
Use a two-tier testing and verification strategy in `Tests/SynoraTests/LifecycleShutdownTests.swift`:
1. **Deterministic Mocked Lifecycle Tests:** Verify cold startup (zero eager model loads), Stage 1 rejection during termination, duplicate concurrent shutdown idempotency, shutdown during active inference/downloads/recording/transcription/TTS/runtime-start, PID-reuse mismatch protection, unrelated process protection, external attach-only preservation, partial-response `.cancelled` persistence + SQLite WAL checkpoint, and `stopAllManagedResources()` keeping the app reusable.
2. **Real Lightweight macOS POSIX Fixture Subprocess & Socket Tests:** Launch standard lightweight macOS binaries (`/bin/sleep`, `/bin/sh -c "trap '' TERM; sleep 30"` for unresponsive escalation, and parent-child `/bin/sh` spawning `/bin/sleep` for descendant cleanup) plus real `Network.framework` loopback `LocalInferenceProxy` listeners to verify on real macOS kernels:
   - Exact `libproc` `proc_bsdinfo` creation-time & `proc_pidpath` verification.
   - Real graceful `SIGTERM` exit and measured shutdown duration.
   - Real identity-reverified `SIGKILL` escalation for a `SIGTERM`-ignoring owned fixture process.
   - Real descendant cleanup so child processes do not survive parent termination.
   - Real crash-orphan persistence (`managed-processes.json`) and verified recovery on simulated relaunch.
   - Real loopback port release verification after proxy stop.
3. **Reproducible Performance & Resource Measurement Procedure:** Documented in `docs/performance.md` and `docs/testing.md`, distinguishing real host measurements from unavailable real-Ollama runs when Ollama is not installed on the test machine.

## Alternatives Considered
1. **Only mock `ProcessLauncher`:** Rejected because mocking alone cannot verify real `libproc` `proc_bsdinfo` structs, real POSIX signals, or real `NWListener` port release on macOS.
2. **Require live Ollama downloads in `swift test`:** Rejected as slow, network-dependent, and prohibited without user authorization.

## Consequences
- Every shutdown and ownership invariant is verified against both deterministic mocks and real macOS kernel primitives in under a few seconds.
