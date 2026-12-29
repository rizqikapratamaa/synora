# ADR-0004: Separation of InferenceProvider and RuntimeManager

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Local providers like Ollama require OS process lifecycle management (binary discovery, starting/stopping servers, port checks, environment configuration, stdout/stderr logs), whereas cloud providers only perform authenticated HTTPS inference.

## Decision
Keep `InferenceProvider` (conversational inference and model execution) strictly separate from `RuntimeManager` (local binary discovery, process ownership, health checks, logs, and lifecycle controls). Cloud providers never conform to `RuntimeManager`.

## Alternatives Considered
1. **Single fat provider protocol with no-op lifecycle methods for cloud:** Rejected because it violates interface segregation and invites accidental runtime UI actions on cloud providers.

## Consequences
- Clean separation between inference networking and OS subprocess management.
- Runtimes UI binds exclusively to `RuntimeManager` implementations.

## Implementation Implications
- `Synora/Providers/Abstractions/InferenceProvider.swift` handles inference and catalog discovery.
- `Synora/Runtime/Abstractions/RuntimeManager.swift` handles process lifecycle; `OllamaRuntimeManager` implements it for Ollama.
