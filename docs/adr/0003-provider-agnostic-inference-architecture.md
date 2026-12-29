# ADR-0003: Provider-Agnostic Inference Architecture

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora must unify local runtimes (Ollama, future MLX/`llama.cpp`) and cloud APIs (OpenAI, Anthropic, Google Gemini, OpenRouter, custom OpenAI-compatible endpoints) inside one workspace without leaking provider-specific wire formats into chat, persistence, or UI layers.

## Decision
Define a capability-based `InferenceProvider` protocol and `ModelCatalogProvider` protocol with normalized request (`InferenceRequest`), streaming event (`InferenceEvent`), and error (`InferenceError`) types, registered in a centralized `ProviderRegistry`.

## Alternatives Considered
1. **Ollama-first UI with cloud bolted on later:** Rejected because coupling chat views to Ollama DTOs creates costly refactors and inconsistent behavior.
2. **OpenAI-only compatibility layer:** Rejected because Ollama (`/api/chat`, `/api/ps`, `/api/show`, `message.thinking`), Anthropic (Messages API), and Gemini have native capabilities and semantics that OpenAI-compatible shims drop.

## Consequences
- Chat, persistence, session tracking, and routing remain completely provider-agnostic.
- Each provider adapter owns request encoding, stream parsing, and capability declaration.

## Implementation Implications
- Protocols live in `Synora/Providers/Abstractions/InferenceProvider.swift`.
- Concrete adapters live in `Synora/Providers/{Ollama,OpenAICompatible,Anthropic,Gemini}/`.
