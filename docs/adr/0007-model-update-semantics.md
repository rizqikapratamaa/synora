# ADR-0007: Model Update Semantics

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Ollama model tags (such as `llama3.2:latest` or `qwen2.5:7b`) are mutable references rather than immutable semantic versions, and Ollama's local REST API does not provide a universal dry-run remote digest check without invoking pull flows. Furthermore, models share content-addressed blobs on disk.

## Decision
Treat runtime updates and model updates separately. Record local model digests and last refresh timestamps. Expose explicit "Refresh" (re-pull) operations per model and in batches for eligible library-backed models, comparing pre-refresh and post-refresh digests to report whether the model actually changed (`updated`, `upToDate`, `skipped`, `failed`). Never fabricate "update available" badges without verified remote digest comparison, never auto-download multi-GB weights without user consent, exclude custom/local-only models from batch refresh, warn before modifying models in active inference, and never claim rollback or manually delete Ollama blobs.

## Alternatives Considered
1. **Scraping registry websites to guess update availability:** Rejected as fragile and undocumented.
2. **Auto-pulling models on app launch:** Rejected due to bandwidth, storage, and user-consent violations.

## Consequences
- Transparent, honest refresh UX with real digest verification and streaming progress/cancellation.
- Logical model sizes are explicitly distinguished from physical deduplicated disk consumption.

## Implementation Implications
- Implemented in `Synora/Services/ModelManagement/ModelManagementService.swift`.
- Uses only documented `/api/tags`, `/api/pull`, `/api/show`, `/api/delete` endpoints.
