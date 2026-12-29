# ADR-0036: Centralized Multimodal Resource Scheduling

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Multimodal workflows combine speech recognition, language/vision-language models, speech synthesis, image processing, and model downloads. On 16 GB Apple Silicon Macs, running heavy STT and VLM models concurrently can trigger severe swap pressure or kernel memory-pressure eviction.

## Decision
Implement `MultimodalResourceScheduler` (conforming to `ResourceScheduler`) to coordinate active heavy slots across `.language`, `.visionLanguage`, `.speechRecognition`, `.speechSynthesis`, and `.artifactDownload`. Support a **Memory-Constrained Multimodal Mode** (defaulting to max 1 heavy concurrent model, sequential Voice pipeline execution: capture → transcribe → optional STT release → LLM → native TTS, bounded image/audio buffers, hysteresis & cooldown). Never claim exact per-model GPU memory attribution or interrupt active inference without authorization.

## Alternatives Considered
1. **Allowing unrestricted parallel local STT + VLM + LLM execution:** Rejected due to memory thrashing on 16 GB unified memory hardware.

## Consequences
- Predictable sequential multimodal execution on 16 GB Macs while scaling smoothly on higher-RAM Macs via dynamic `ProcessInfo.physicalMemory` discovery.

## Implementation Implications
- Implemented in `Synora/Services/ResourceMonitoring/ResourceScheduler.swift`.
