# ADR-0026: Capability-Based Multimodal Provider Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Extending Synora beyond text-only language models introduces speech recognition (STT), speech synthesis (TTS), voice activity detection (VAD), native optical character recognition (OCR), vision-language inference, embeddings, and future realtime audio. Forcing every provider into a single monolithic protocol would require cloud APIs or OS services like `AVSpeechSynthesizer` and Apple Vision to stub unsupported process-lifecycle or chat methods.

## Decision
Use capability composition via independent protocols (`ModelProvider`, `LanguageModelProvider`, `SpeechRecognitionProvider`, `SpeechSynthesisProvider`, `RealtimeAudioProvider`, `VoiceActivityDetectionProvider`, `OpticalCharacterRecognitionProvider`, `EmbeddingProvider`, `ModelArtifactManager`, `RuntimeManager`, and `ResourceScheduler`). Separate `ExecutionLocation` (`.local`, `.remoteSelfHosted`, `.cloud`, `.nativeOS`) from model capabilities so UI surfaces adapt dynamically without assuming every model is a language model or hosted by Ollama.

## Alternatives Considered
1. **Single fat `AIProvider` protocol with optional methods:** Rejected because it breaks interface segregation and obscures capability checks at compile time.

## Consequences
- Providers implement only the capabilities they genuinely support.
- Dictation (STT), language inference (LLM), OCR, and read-aloud (TTS) compose independently across local, native OS, and cloud engines under privacy gates.

## Implementation Implications
- Defined in `Synora/Providers/Abstractions/MultimodalProviders.swift`.
- `ExecutionLocation` extended in `Synora/Core/Domain/ProviderIdentity.swift`.
