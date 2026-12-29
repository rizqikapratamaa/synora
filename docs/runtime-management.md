# Runtime Management & Application-Owned Lifecycle

## Discovery Order (`OllamaDiscovery`)
1. User-configured custom executable path (validated via `InputValidator`).
2. Apple Silicon Homebrew path: `/opt/homebrew/bin/ollama`.
3. Intel Homebrew / Unix path: `/usr/local/bin/ollama`.
4. Official macOS app bundle CLI: `/Applications/Ollama.app/Contents/Resources/ollama`.
5. Current `PATH` search.
6. Live HTTP endpoint probe (`GET http://<host>:<port>/api/version`) to detect an already-running external server.

`LocalOpenAIRuntimeManager` similarly discovers native `llama-server` (`llama.cpp`) and `mlx_lm.server` (`MLX`).

## Explicit Ownership Model (ADR-0005, ADR-0044, ADR-0045, ADR-0049)
- **Synora-Managed (`managedBySynora`):** Spawned lazily by Synora via `Foundation.Process` with structured `Process.arguments` arrays and loopback-only defaults (`127.0.0.1`). Every owned process is registered in `ManagedProcessRegistry` with its PID, kernel process creation timestamp (`proc_bsdinfo.pbi_start_tvsec`/`pbi_start_tvusec`), canonical `proc_pidpath`, and ownership token—preventing PID-reuse errors. Before terminating a managed runtime, Synora snapshots verified descendants (such as `ollama runner`) via `libproc` so no owned runner survives shutdown.
- **External Attach-Only (`externalAttachOnly`):** Detected when another runtime (e.g., `Ollama.app`, `brew services`, or a terminal session) already listens on the configured port. Synora attaches safely in read-only lifecycle mode, **refuses to silently stop or modify the external process**, and visibly discloses in `ResourcesView` and `RuntimesView` that the external runtime will remain active after Synora quits. Users can switch via the explicit **External Runtime Migration Workflow** in `RuntimesView`.

## Dynamic vs. Restart-Required Configuration
- **Dynamic (no restart):** Per-request `keep_alive`, manual model load/unload, generation options (`temperature`, `num_ctx`, `top_p`, `top_k`, `seed`, `repeat_penalty`, `think`).
- **Restart-Required (managed server only):** `OLLAMA_HOST`, `OLLAMA_MAX_LOADED_MODELS`, `OLLAMA_NUM_PARALLEL`, `OLLAMA_CONTEXT_LENGTH`, `OLLAMA_KEEP_ALIVE` default.

## Strict Complete Shutdown Contract (ADR-0041–ADR-0047)
- **Window close (`⌘W`):** Keeps Synora running in the menu bar; does not terminate the app.
- **Quit (`⌘Q`, App menu Quit, Dock Quit):** Triggers native AppKit deferred termination (`applicationShouldTerminate` → `.terminateLater` → `reply(toApplicationShouldTerminate: true)`) driving `ApplicationLifecycleCoordinator`'s idempotent **8-stage bounded shutdown**:
  1. Enter shutdown mode (reject new work; disable crash auto-restart).
  2. Cancel active inference, downloads, benchmarks, voice/STT, MCP/installer workers, and `URLSession` tasks.
  3. Mark partial replies `.cancelled`, persist conversations/settings/usage, and flush SQLite (`PRAGMA wal_checkpoint(TRUNCATE);`).
  4. Release scheduler slots, loaded markers, and in-memory buffers.
  5. Stop dependent proxy and Synora-owned runtimes + verified descendants (`SIGTERM` → bounded wait → re-verify `(pid, startTime, executablePath)` → `SIGKILL` escalation ONLY if confirmed owned and unresponsive).
  6. Stop `AVAudioEngine`, remove mic taps, discard temporary mic WAV files, stop `AVSpeechSynthesizer`, and cancel monitoring loops.
  7. Verify zero owned PIDs and zero owned loopback ports remain.
  8. Reply to AppKit termination (within overall 10s cap; displays lightweight HUD only if shutdown exceeds 300ms).
- **Manual "Stop All Managed Resources":** Accessible from `ResourcesView`, `RuntimesView`, `MenuBarContentView`, `SettingsView`, and the app menu. Runs Stages 2–7 while keeping Synora open for lazy restart, never deleting installed models or saved conversations.
- **Crash Recovery (Best-Effort, Zero Daemons):** `ManagedProcessRegistry` persists active records atomically to `~/Library/Application Support/Synora/managed-processes.json`. On subsequent launch, confirmed orphans (verified by creation timestamp + executable path) are cleaned up safely while reused PIDs are never signaled.
