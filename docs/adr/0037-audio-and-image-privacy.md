# ADR-0037: Audio and Image Privacy Boundaries

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Voice recordings, audio files, screenshots, photos, and PDF documents often contain highly sensitive personal or enterprise data.

## Decision
Enforce uniform privacy invariants across all modalities:
1. Never silently activate the microphone or record in the background; display a visible recording indicator whenever active and release the audio engine immediately on stop.
2. Never persist raw microphone recordings to disk by default (temp buffers are deleted immediately after transcription unless the user explicitly exports/saves).
3. Enforce Strict Local-Only Mode across STT, TTS, Vision, OCR, and Document summarization.
4. Require explicit local-to-cloud authorization before transmitting local audio, transcripts, images, screenshots, or documents to any cloud provider.
5. Strip EXIF/GPS metadata from cloud-bound images by default and treat all transcribed audio, OCR text, and image contents strictly as untrusted model inputs.

## Alternatives Considered
1. **Auto-archiving all voice recordings for replay:** Rejected as a default privacy violation.

## Consequences
- Consistent privacy guarantees across text, voice, vision, and documents.

## Implementation Implications
- Enforced across `NativeAudioCaptureService`, `ImageProcessingService`, `OpenAISpeechProvider`, `ModelRouter`, `ChatViewModel`, and `TranscribeView`.
