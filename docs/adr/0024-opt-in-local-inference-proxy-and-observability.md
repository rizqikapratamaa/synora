# ADR-0024: Opt-In Local Inference Proxy and Phase 4 Observability

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Phase 4 introduces advanced observability: tracking external clients routed through Synora, repeatable inference benchmarking, side-by-side model comparison, and lightweight remote manifest update checks. Each capability touches security, privacy, persistence, and network boundaries and must uphold Synora's local-first and no-fabricated-telemetry principles.

## Decision
1. **Opt-In Loopback Local Inference Proxy (`LocalInferenceProxy`):**
   - Built natively on Apple's `Network.framework` (`NWListener`/`NWConnection`) with zero third-party server dependencies.
   - **Disabled by default**; binds strictly to loopback (`127.0.0.1`, default port `11435`, validated via `InputValidator`).
   - Streams HTTP requests/responses to the configured local Ollama upstream with bounded concurrency (`maxConcurrentRequests`), request timeouts, cancellation propagation, and explicit client labeling (`X-Synora-Client` header or `User-Agent`).
   - **Zero prompt/response logging by default**; records only metadata (method, path, client label, status code, latency, byte counts) and surfaces active/historical proxy requests in `InferenceSessionTracker`.
   - Clearly discloses in UI that only requests routed through the proxy port are observable.
2. **Inference Benchmarking & SQLite Migration `v2 -> v3`:**
   - Persist benchmark runs in a new `benchmark_runs` SQLite table via a backward-compatible `PRAGMA user_version = 3` migration in `SQLiteDatabase`.
   - Measure TTFT and wall-clock durations via `ContinuousClock`, read runtime/provider-reported throughput when supplied, and capture host-level unified memory before/after (explicitly labeled as host-level delta, never per-request isolated VRAM).
   - Never execute cloud benchmarks automatically without explicit user initiation.
3. **Side-by-Side Model Comparison (`CompareViewModel` / `CompareView`):**
   - Dispatches identical prompts concurrently to two selected models via `InferenceProvider`.
   - Enforces Strict Local-Only Mode and requires explicit user confirmation when targeting a cloud model.
4. **Opt-In Remote Manifest Digest Check (`OllamaRegistryCheckService`):**
   - Uses lightweight metadata-only OCI registry `HEAD` / manifest inspection against `https://registry.ollama.ai` (zero weight downloads).
   - Strictly opt-in (manual trigger or opt-in setting), blocked unconditionally in Local-Only Mode, skips custom/local-only models, and returns `.indeterminate` rather than fabricating "update available" when digest formats cannot be matched reliably.

## Alternatives Considered
1. **Adding SwiftNIO / Vapor for the local proxy:** Rejected to maintain zero third-party dependencies and keep binary size and idle memory minimal.
2. **Global transparent HTTP interception / system proxy:** Rejected as invasive, risky, and incompatible with least privilege.

## Consequences
- Zero new third-party dependencies; clean `v2 -> v3` database upgrade path; full unit-testability of HTTP framing, concurrency limits, benchmark aggregation, comparison consent, and registry digest comparisons.

## Implementation Implications
- `SQLiteDatabase.currentSchemaVersion` increments from `2` to `3`.
- New services: `Synora/Services/Proxy/LocalInferenceProxy.swift`, `Synora/Services/Benchmarking/BenchmarkService.swift`, `Synora/Services/ModelManagement/OllamaRegistryCheckService.swift`.
- New UI destinations: `Compare` and `Benchmarks`, plus proxy controls in `Sessions`/`Runtimes` and opt-in manifest update checks in `Models`.
