# ADR-0013: Inference Telemetry Accuracy

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Inference providers report metrics inconsistently: Ollama returns exact nanosecond timings (`total_duration`, `load_duration`, `prompt_eval_duration`, `eval_duration`) and counts (`prompt_eval_count`, `eval_count`) on the final chunk, whereas many cloud APIs only supply final token usage and no server-side load duration.

## Decision
Tag inference metrics with explicit provenance (`measured`, `providerReported`, `estimated`, `unavailable`). Compute client-side Time to First Token (TTFT) and wall-clock request duration using `ContinuousClock` (measured). Calculate Ollama generation speed (`eval_count / (eval_duration / 1e9)`) from final provider-reported fields rather than counting streamed chunks as tokens. Never fabricate live per-token speed when the provider only reports final counts, and never claim per-conversation unified/GPU memory attribution.

## Alternatives Considered
1. **Counting streamed chunks as tokens:** Rejected because a single chunk can hold zero, partial, or multiple tokens.

## Consequences
- Every number in the Inference Inspector is verifiable and accurately sourced.

## Implementation Implications
- `InferenceMetrics` in `Synora/Core/Domain/ConversationModels.swift` stores separate provenance-aware fields.
