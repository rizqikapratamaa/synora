# ADR-0032: Half-Duplex Voice Conversation State Machine

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Voice conversations coordinate microphone capture, optional voice activity detection, speech recognition, language-model streaming, and speech synthesis. Without an explicit state machine and half-duplex playback muting, assistant audio output can re-trigger the microphone and create runaway feedback loops.

## Decision
Model voice conversations with an explicit deterministic state machine (`VoiceSessionState`: `idle`, `requestingPermission`, `listening`, `recording`, `transcribing`, `preparingInference`, `generating`, `speaking`, `interrupted`, `completed`, `failed`) validated via `canTransition(from:to:)`. Start with half-duplex interaction: microphone capture and VAD are strictly halted while `.speaking` is active, and any stage supports immediate cancellation. Persist voice turns cleanly into the active `Conversation` history.

## Alternatives Considered
1. **Immediate full-duplex realtime audio with software AEC:** Deferred to Phase F so the initial voice pipeline is deterministic, reliable, and free of echo loops.

## Consequences
- Predictable transitions, zero feedback loops, and unit-testable state invariants.

## Implementation Implications
- Implemented in `Synora/Services/Speech/VoiceSessionCoordinator.swift` and `Synora/Features/Voice/VoiceModeView.swift`.
