# ADR-0029: WhisperKit Evaluation and Local Speech Recognition Engines

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora needs multilingual local speech-to-text on Apple Silicon—prioritizing Indonesian (`id`) and English (`en`) without defaulting to English-only models—while maintaining fast, offline, zero-bloat builds and honest real-time vs. batch semantics.

## Decision
Evaluated WhisperKit (`argmaxinc/argmax-oss-swift`, MIT license with Apache-2.0 vendored Hub/Tokenizers). Because importing `argmax-oss-swift` into `Package.swift` introduces heavy external transitive packages (`swift-transformers`, Hub downloaders) and network-dependent SwiftPM resolution, Synora adopts a two-engine zero-dependency local STT architecture first while keeping WhisperKit cleanly pluggable behind `SpeechRecognitionProvider`:
1. **`AppleSpeechRecognitionProvider` (`Speech.framework`, `.nativeOS`):** Zero-download, offline-capable (`requiresOnDeviceRecognition = true`) multilingual recognition supporting Indonesian (`id-ID`) and English (`en-US`) out of the box on macOS 14+.
2. **`WhisperCppSpeechProvider` (`.local`, MIT `whisper.cpp` CLI + `SpeechModelArtifactManager`):** Structured `Process.arguments` adapter for multilingual GGML Whisper models (`tiny`, `base`, `small`, `medium`, `large-v3-turbo`) with JSON segment/word timestamps, auto language detection, manual language selection (`id`, `en`, etc.), and translation.
3. **Optional `OpenAISpeechProvider` (`.cloud`):** Official `/v1/audio/transcriptions` BYOK adapter gated on Local-Only Mode and explicit cloud consent.

Clearly label batch vs. incremental transcription and never advertise false realtime streaming when running batch transcription.

## Alternatives Considered
1. **Adding `argmax-oss-swift` immediately as a hard SwiftPM dependency:** Deferred to an optional future package/plugin so core Synora retains zero external dependencies, deterministic offline CI, and a lightweight binary.

## Consequences
- Immediate offline multilingual dictation on macOS without requiring multi-GB downloads, plus full multilingual Whisper model management when `whisper-cli` is installed.
- WhisperKit CoreML integration remains a clean drop-in `SpeechRecognitionProvider` conforming type when desired.

## Implementation Implications
- `Synora/Services/Speech/AppleSpeechRecognitionProvider.swift`, `WhisperCppSpeechProvider.swift`, `OpenAISpeechProvider.swift`.
- `NSSpeechRecognitionUsageDescription` added to `Synora/Resources/Info.plist`.
