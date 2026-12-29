# ADR-0038: Multimodal Telemetry Accuracy

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Multimodal operations introduce non-token metrics: speech audio duration, Real-Time Factor (`RTF = transcriptionDuration / audioDuration`), TTS latency, image preprocessing duration, and provider-specific multimodal billing (e.g., audio minutes, TTS characters, image inputs).

## Decision
Define explicit provenance-tagged telemetry structs (`SpeechRecognitionMetrics`, `SpeechSynthesisMetrics`, `VisionMetrics`, `MultimodalUsageRecord`) instead of fabricating fake token counts for audio or images. Calculate `realTimeFactor` strictly as `transcriptionDurationSeconds / audioDurationSeconds` when `audioDurationSeconds > 0`, and label every metric as `.measured`, `.providerReported`, `.runtimeReported`, `.estimated`, or `.unavailable`.

## Alternatives Considered
1. **Converting audio seconds into synthetic token equivalents:** Rejected as inaccurate and misleading for cloud billing.

## Consequences
- Honest observability across the Chat Inference Inspector, Voice Mode, Transcribe Workspace, and Usage screen.

## Implementation Implications
- Defined in `Synora/Core/Domain/MultimodalModels.swift` and rendered in `ChatWorkspaceView` and `UsageView`.
