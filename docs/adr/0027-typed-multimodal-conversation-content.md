# ADR-0027: Typed Multimodal Conversation Content and External Attachment Storage

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Storing multimodal content solely inside a plain-text `content` column and inlining multi-megabyte base64 blobs inside `messages` bloats the SQLite WAL database, causes duplicate copies when branching conversations, and blurs the distinction between original attachments, processed representations, transcriptions, and OCR outputs.

## Decision
Represent message payloads with typed `MessageContentPart` entries (`.text`, `.image`, `.audio`, `.document`, `.transcription`, `.ocrResult`, `.toolResult`) alongside backward-compatible text content. Persist large binary artifacts externally via `AttachmentStore` under `~/Library/Application Support/Synora/Attachments/` keyed by stable attachment UUIDs, tracked by SQLite `v5` `attachments` and `message_attachments` reference tables. Conversation branching increments reference counts so deleting one branch never orphans or corrupts shared attachments.

## Alternatives Considered
1. **Storing raw image/audio BLOBs directly inside SQLite rows:** Rejected due to WAL growth, high memory copying, and branch duplication overhead.

## Consequences
- Existing `v1`–`v4` text conversations migrate seamlessly with zero data loss.
- Clear provenance separates original user files, resized/EXIF-stripped provider payloads, derived transcriptions, and native OCR results.

## Implementation Implications
- SQLite `PRAGMA user_version = 5` migration in `Synora/Core/Persistence/SQLiteDatabase.swift`.
- External file management in `Synora/Core/Persistence/AttachmentStore.swift`.
