# ADR-0031: Native Speech Synthesis Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora needs reliable, zero-dependency local read-aloud for assistant responses and voice conversation mode without bundling multi-hundred-megabyte neural TTS weights or requiring a Python environment.

## Decision
Implement `NativeSpeechSynthesisService` using Apple's `AVSpeechSynthesizer` (`.nativeOS`) conforming to `SpeechSynthesisProvider`, supporting voice discovery, language selection (including Indonesian and English voices installed on macOS), rate/pitch/volume controls, play/pause/resume/stop, and progress callbacks. Distinguish locally installed voices from downloadable voices rather than blindly advertising every OS voice as offline-capable. Provide an optional BYOK `OpenAISpeechProvider` TTS adapter (`/v1/audio/speech`) and keep `SpeechSynthesisProvider` open for future local adapters (Kokoro, Piper).

## Alternatives Considered
1. **Requiring a Python `kokoro`/`piper` sidecar in Phase B:** Rejected to preserve native-first, zero-Python-dependency principles.

## Consequences
- Instant read-aloud across Chat and Voice Mode with minimal RAM footprint and zero model downloads.

## Implementation Implications
- Implemented in `Synora/Services/Speech/NativeSpeechSynthesisService.swift`.
