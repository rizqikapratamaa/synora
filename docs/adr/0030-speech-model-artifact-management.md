# ADR-0030: Speech Model Artifact Management

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Local Whisper speech models range from ~75 MB (`ggml-tiny.bin`) to ~1.6 GB (`ggml-large-v3-turbo.bin`). Downloading weights silently, allowing concurrent writes to the same file, or leaving partially downloaded corrupted files breaks reliability and violates user consent.

## Decision
Implement `SpeechModelArtifactManager` conforming to `ModelArtifactManager` storing downloaded multilingual GGML models in `~/Library/Application Support/Synora/Models/Whisper/`. Enforce explicit user-triggered downloads only, per-model download deduplication locks, atomic `.part` temporary files moved into place on completion, SHA-256 verification via `CryptoKit` when reference hashes are known, cancellation cleanup, version/size inspection, and confirmed deletion.

## Alternatives Considered
1. **Bundling Whisper weights inside `Synora.app`:** Rejected due to massive app bundle bloat.

## Consequences
- Clean, safe artifact storage unified in the **Models** UI alongside local language and vision models.

## Implementation Implications
- Implemented in `Synora/Services/Speech/SpeechModelArtifactManager.swift`.
