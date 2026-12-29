# ADR-0009: Unified Streaming Events Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Providers stream responses in incompatible formats: Ollama uses newline-delimited JSON (NDJSON), OpenAI/OpenRouter/Anthropic use Server-Sent Events (SSE) with different JSON payloads, and Gemini uses SSE/chunked JSON. Network packets frequently split UTF-8 lines or JSON objects across chunks.

## Decision
Normalize all provider streams into `AsyncThrowingStream<InferenceEvent, Error>` with explicit events: `.started`, `.modelLoading`, `.textDelta`, `.reasoningDelta`, `.toolCallDelta`, `.usage`, `.completed`, `.cancelled`. Implement a shared `StreamLineParser` that buffers partial bytes until complete newline delimiters arrive, handles both NDJSON and SSE `data:`/`event:` framing, never assumes chunk == token, and propagates Swift Task cancellation to cancel underlying `URLSession` tasks cleanly. Batch UI updates in `ChatViewModel` to avoid excessive SwiftUI recomputation.

## Alternatives Considered
1. **Per-provider UI streaming handlers:** Rejected due to duplicated cancellation, error handling, and buffering bugs.
2. **Non-streaming requests only:** Rejected as unacceptable UX for conversational AI.

## Consequences
- Consistent streaming, cancellation, and error semantics across local and cloud providers.
- Cancellation closes client streams immediately without falsely claiming remote server computation stopped unless confirmed.

## Implementation Implications
- `InferenceEvent` in `Synora/Core/Domain/InferenceEvents.swift`.
- `StreamLineParser` in `Synora/Core/Networking/HTTPClient.swift`.
