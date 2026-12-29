# ADR-0028: Native Audio Capture Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Voice dictation and voice conversation require low-latency macOS microphone access with input device selection, live audio level monitoring, bounded memory buffering, and clean conversion to 16 kHz mono PCM WAV for local speech recognition engines.

## Decision
Implement `NativeAudioCaptureService` using Apple's native `AVFoundation` (`AVAudioEngine`, `AVAudioConverter`, `AVCaptureDevice`). Enforce explicit macOS microphone authorization (`NSMicrophoneUsageDescription`), show a persistent visible recording indicator whenever capture is active, bound maximum capture duration/memory, convert audio cleanly to 16 kHz mono PCM, handle device disconnection safely, release the audio engine immediately when recording stops, and never record in the background or retain raw microphone audio by default.

## Alternatives Considered
1. **Spawning external CLI tools (`ffmpeg`/`sox`) to capture microphone audio:** Rejected due to external binary dependency, poor macOS permission UX, and lack of real-time audio metering.

## Consequences
- Native Apple Silicon efficiency, accurate macOS privacy indicator integration, and testable state/buffer invariants.

## Implementation Implications
- Implemented in `Synora/Services/Audio/NativeAudioCaptureService.swift`.
- `NSMicrophoneUsageDescription` added to `Synora/Resources/Info.plist`.
