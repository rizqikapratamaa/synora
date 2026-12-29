# Synora Multimodal Architecture (Audio, Voice, Vision, OCR & Documents)

> **Every model. Every modality. One workspace. Your control.**

## 1. Capability-Based Provider Composition (ADR-0026)
Synora separates execution location (`.local`, `.remoteSelfHosted`, `.cloud`, `.nativeOS`) from provider capabilities using independent protocols in [MultimodalProviders.swift](../Synora/Providers/Abstractions/MultimodalProviders.swift):

- `LanguageModelProvider` (`InferenceProvider`) — text & vision-language inference (Ollama, llama.cpp, MLX, OpenAI, Anthropic, Gemini, OpenRouter).
- `SpeechRecognitionProvider` — `AppleSpeechRecognitionProvider` (native on-device macOS `SFSpeechRecognizer`), `WhisperCppSpeechProvider` (`whisper-cli` + multilingual GGML models), and `OpenAISpeechProvider` (BYOK `/v1/audio/transcriptions`).
- `SpeechSynthesisProvider` — `NativeSpeechSynthesisService` (`AVSpeechSynthesizer`), extensible to future local Kokoro/Piper adapters.
- `VoiceActivityDetectionProvider` — `EnergyVoiceActivityDetector` (RMS/silence detection with assistant-playback suppression).
- `OpticalCharacterRecognitionProvider` — `NativeOCRService` (Apple Vision `VNRecognizeTextRequest`).
- `ModelArtifactManager` — `SpeechModelArtifactManager` (atomic `.part` downloads, SHA-256 verification, deduplication, storage under `~/Library/Application Support/Synora/Models/Whisper/`).
- `ResourceScheduler` — `MultimodalResourceScheduler` (memory-constrained sequential multimodal coordination).

## 2. Audio Capture & Voice Conversation Lifecycle (ADR-0028, ADR-0032)
- `NativeAudioCaptureService` uses `AVAudioEngine` + `AVAudioConverter` to capture microphone input into temporary 16 kHz mono Int16 PCM WAV files with live RMS metering (`AudioLevelMeterView`), a persistent visible `RecordingIndicatorBadge`, bounded maximum duration, and immediate hardware release on stop/cancel.
- Raw microphone recordings are **never** persisted permanently by default (`NativeAudioCaptureService.discardTemporaryClip`).
- `VoiceSessionCoordinator` enforces a deterministic half-duplex state machine (`idle` → `requestingPermission` → `recording` → `transcribing` → `preparingInference` → `generating` → `speaking` → `completed`), strictly closing the microphone during `.speaking` to prevent acoustic feedback loops.

## 3. Speech Recognition & WhisperKit Evaluation (ADR-0029, ADR-0030)
- **Multilingual priority:** Defaults to multilingual recognition (`auto`, Indonesian `id`, English `en`, and 90+ languages); never defaults to English-only Whisper models.
- **WhisperKit evaluation:** WhisperKit (`argmaxinc/argmax-oss-swift`, MIT + Apache-2.0 vendored Hub/Tokenizers) was evaluated and deferred as a mandatory SwiftPM dependency so core Synora remains zero-external-dependency and offline-buildable. `SpeechRecognitionProvider` is designed so a WhisperKit CoreML adapter plugs in cleanly without changing callers.
- **Transcription Workspace (`TranscribeView`):** Imports WAV/MP3/M4A/AAC/FLAC via picker or drag-and-drop, inspects duration, supports playback, edits & searches timestamped segments, exports TXT/Markdown/SRT/WebVTT/JSON (gating SRT/WebVTT on reliable timestamps), and offers consent-gated AI summarization.

## 4. Vision, Image Processing, OCR & PDF Documents (ADR-0033, ADR-0034, ADR-0035)
- **Dynamic Vision Discovery:** `OllamaProvider` inspects `POST /api/show` `capabilities` (`"vision"`) rather than assuming every variant in a family supports images.
- **Image Processing (`ImageProcessingService`):** Uses `ImageIO` / `CoreGraphics` to validate real image headers (PNG, JPEG, HEIC, WebP, GIF), normalize EXIF orientation, optionally resize/compress, strip EXIF/GPS metadata for cloud transfers by default, and extract macOS clipboard screenshots (`NSPasteboard`).
- **Native OCR (`NativeOCRService`):** Extracts visible text offline via Apple Vision without loading a VLM; users choose Native OCR, Vision-Language analysis, or both.
- **Document Understanding (`DocumentUnderstandingService`):** Uses `PDFKit` + Apple Vision to inspect PDFs and process only user-selected pages incrementally (Embedded Text, Scanned OCR, or Rendered Page Images).

## 5. Multimodal Persistence & External Attachments (ADR-0027)
- SQLite `v5` adds `messages.content_parts_json` (`MessageContentPart`), `attachments`, `message_attachments` (reference-counted external blobs under `~/Library/Application Support/Synora/Attachments/`), and `multimodal_usage_records` (non-token audio seconds, TTS characters, vision images).
- Conversation branching preserves shared attachment references; `AttachmentStore.pruneOrphanedAttachments()` removes files only when zero message references remain.

## 6. Multimodal Resource Scheduling (ADR-0036)
- `MultimodalResourceScheduler` enforces Memory-Constrained Sequential Multimodal Mode by default (max 1 concurrent heavy workload across STT, LLM, VLM), allowing lightweight native OCR and TTS while preventing concurrent multi-GB model thrashing on 16 GB Apple Silicon Macs.
