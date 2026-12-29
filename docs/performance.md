# Performance Engineering, Shutdown Timing & Measurement Methodology

## Engineering Targets

These are engineering targets (not guarantees across all workloads):

- **Idle memory footprint:** `< 100–120 MB` RSS for the `Synora` UI process itself (measured separately from Ollama and model runner processes).
- **Idle CPU utilization:** `< 1%` when idle and runtimes are stopped or quiet.
- **Zero eager model loading:** Launching Synora never automatically loads an LLM, allocates GPU weights, or spawns local runtime servers.
- **Bounded shutdown:** Normal shutdown target `1–3 s`; graceful process timeout `4 s` (default policy cap `5 s`); hard overall shutdown deadline `10 s`.
- **Bounded storage:** Log ring buffer capped at 500 entries; resource history capped at 120 snapshots; session history capped at 200 records.
- **Adaptive polling:** `SystemResourceMonitor` polls at `2s` when the Resources/Overview screens are active and foregrounded, `5s` during general active use, and `15s` when backgrounded/inactive.
- **Streaming UI responsiveness:** `ChatViewModel` batches rapid streaming deltas (~30 ms flush cadence) so SwiftUI does not re-layout entire conversations on every network chunk.

## Unified Memory Release Semantics (ADR-0048)

Apple Silicon shares a single unified memory pool across CPU, GPU (Metal), ANE, and macOS caches.
- Quitting Synora releases all Synora-owned references and stops all Synora-owned inference servers and verified model runners.
- Synora **never** calls `purge`, requires `sudo`, or manipulates macOS file caches to fabricate memory drops.
- Activity Monitor may still display reclaimable macOS file caches or compressed pages after termination. The authoritative acceptance criterion is **zero remaining Synora-owned processes, runners, and listening sockets**, making all inference memory immediately reclaimable by macOS.

## Reproducible Verification Measurements (2026-12-29)

Measured directly on this host (`macOS 27.3.1`, `arm64`, `16.0 GiB` unified memory, Xcode `27.3`, Swift `6.4.4`):

### 1. Packaged `build/Synora.app` Cold Launch & AppKit Quit
- **App Bundle Size:** `14 MB` (Release `arm64`, zero third-party SwiftPM dependencies).
- **Cold Launch Child Processes Spawned:** `0` (strict lazy startup verified; external `ollama` v0.40.26 on `127.0.0.1:11434` detected in attach-only mode).
- **Idle `Synora.app` RSS:** `108.7 MiB` (observed 2.5s after launch).
- **Graceful Quit (`applicationShouldTerminate` → `.terminateLater` → `reply(true)`):** exited `rc = 0` in **`0.149 s`**.
- **External Ollama (PID `7154` on `127.0.0.1:11434`):** **Untouched** (still listening after quit).

### 2. Live Synora-Managed Ollama (`v0.40.26`) + `gemma3:4b` (3.4 GB) Inference & Shutdown (`SYNORA_RUN_LIVE_OLLAMA_VERIFY=1`)
Run on an isolated loopback port (`127.0.0.1:19434`) without touching the user's external Ollama server on port `11434`:
- **Managed Ollama Server PID:** `22203`
- **Spawned Descendant Model Runner PID (observed via `libproc`):** `[22207]`
- **Inference Verified:** Loaded `gemma3:4b`, streamed reply `"OK"`.
- **8-Stage Shutdown Duration:** **`0.031 s`** (`isClean = true`).
- **Remaining Owned PIDs / Runners / Ports:** `0` owned PIDs, `0` surviving runners, `0` listening sockets on `127.0.0.1:19434`.
- **Host Unified Memory (measured via `host_statistics64`):**
  - Before launch: `12.42 GB` used (`4.83 GB` compressed)
  - During `gemma3:4b` inference: `12.95 GB` used (`5.18 GB` compressed)
  - 500ms after 8-stage shutdown: `9.53 GB` used (`4.99 GB` compressed)
- **Measurement Limitations:** Host-wide unified memory includes concurrent OS/desktop apps and reclaimable macOS caches; process/descendant exit and port closure (`libproc` + TCP connect probe) are the deterministic proof of ownership cleanup.

### 3. Deterministic POSIX Fixture Subprocess Verification (`swift test`)
- Graceful `SIGTERM` fixture (`/bin/sleep`): **`0.034 s`** (`outcome == .gracefulSIGTERM`).
- Parent-child descendant cleanup (`/bin/sh` → `/bin/sleep`): **`0.116 s`** (`descendantsRemaining == 0`, both dead).
- Unresponsive `SIGTERM`-trapping fixture (`/bin/sh` trap): **`1.031 s`** (`outcome == .escalatedSIGKILL` after identity re-verification).
- Crash-orphan recovery on relaunch + reused-PID safety: **`0.035 s`** (orphan stopped, unrelated PID untouched).
- Loopback `NWListener` proxy port release: **`0.042 s`** (port verified closed).

## Command-Line Measurement Commands

```bash
# Inspect Synora RSS (KB) and CPU (%)
ps -o pid,rss,%cpu,comm -p $(pgrep -x Synora)

# Run opt-in live Ollama lifecycle & memory verification (requires locally installed Ollama + 1 model)
SYNORA_RUN_LIVE_OLLAMA_VERIFY=1 swift test --filter liveOllamaVerification
```
