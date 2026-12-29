# ADR-0011: Context Management Strategy

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Local models on 16 GB Apple Silicon Macs have tight KV-cache memory budgets, and cloud models enforce strict context limits. Silently dropping earlier messages confuses users, while pretending heuristic counts are exact tokens misleads them.

## Decision
Separate persisted full conversation history from the transmitted prompt window. Implement `ContextManager` and `TokenEstimator` using a documented heuristic (~4 chars/token + per-message framing overhead + system prompt overhead) explicitly labeled as approximate unless provider-reported token counts are returned. Default local context length to a conservative 4096 tokens, surface budget warnings at 80%/95% utilization, and offer explicit user-controlled context trimming (keeping system prompt and recent turns) or starting a fresh conversation without deleting persisted history.

## Alternatives Considered
1. **Bundling multi-MB tokenizer tables for every model family:** Rejected as disproportionate bloat for Phase 1–3; exact tokenizers can be added later as optional capability modules.
2. **Silent sliding-window truncation:** Rejected because users must always know what context is transmitted.

## Consequences
- Full conversation history is never silently destroyed.
- Users receive clear approximate budget warnings and explicit trim controls.

## Implementation Implications
- `Synora/Core/Utilities/TokenEstimator.swift` and `Synora/Services/Conversations/ContextManager.swift`.
