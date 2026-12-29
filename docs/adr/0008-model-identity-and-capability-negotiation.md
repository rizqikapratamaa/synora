# ADR-0008: Model Identity and Capability Negotiation

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Similarly named models (e.g., `gpt-4o`, `llama3.2`, `claude-3-7-sonnet`) can exist across multiple providers (OpenAI, OpenRouter, custom proxies, Ollama) with different context windows, pricing, streaming behavior, and reasoning support.

## Decision
Assign every model a composite provider-qualified identity `ModelID(providerID:modelName:)` serialized canonically as `<providerID>::<modelName>`. Store explicit `ModelCapabilities` (streaming, reasoning/thinking, tool calling, structured output, input/output modalities, context window) along with `MetadataProvenance` (`verified`, `providerReported`, `estimated`, `userConfigured`, `unavailable`). Dynamically discover models via provider APIs where supported and permit manual model registration for custom OpenAI-compatible endpoints.

## Alternatives Considered
1. **Bare string model names:** Rejected due to collisions across OpenRouter, OpenAI, and custom endpoints.
2. **Hardcoded static model lists:** Rejected because cloud catalogs evolve continuously.

## Consequences
- Persisted messages unambiguously record which provider and model generated them.
- UI controls (e.g., thinking toggle, context limit, parameter sliders) enable or hide dynamically based on declared capabilities.

## Implementation Implications
- Defined in `Synora/Core/Domain/ModelIdentity.swift`.
- Every assistant message stores `providerID`, `modelID`, and optional `modelDigest`.
