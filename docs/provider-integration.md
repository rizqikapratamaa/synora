# Provider Integration Guide

## Unified Abstractions

Every inference backend conforms to `InferenceProvider` (and optionally `ModelCatalogProvider`) in `Synora/Providers/Abstractions/InferenceProvider.swift`:

- **`ProviderIdentity` / `ProviderKind`:** `.ollama`, `.openAI`, `.anthropic`, `.gemini`, `.openRouter`, `.openAICompatible`
- **`ProviderCapabilities`:** Declares streaming, reasoning/thinking, tool calling, dynamic model discovery, usage reporting, cost estimation availability, and system prompt support.
- **Normalized Stream:** `stream(request: InferenceRequest) -> AsyncThrowingStream<InferenceEvent, Error>`

## Implemented Providers

| Provider | Wire Format | Auth | Reasoning Field | Dynamic Discovery |
|---|---|---|---|---|
| **Ollama (Local)** | NDJSON (`POST /api/chat`) | None (loopback) | `message.thinking` + `think` param | `GET /api/tags`, `POST /api/show`, `GET /api/ps` |
| **OpenAI** | SSE (`POST /v1/chat/completions`) | `Authorization: Bearer <key>` | `reasoning_content` / `reasoning` | `GET /v1/models` |
| **OpenRouter** | SSE (`POST /api/v1/chat/completions`) | `Authorization: Bearer <key>` | `reasoning` / `reasoning_content` | `GET /api/v1/models` |
| **OpenAI-Compatible** | SSE (`POST <base>/chat/completions`) | Optional `Bearer <key>` | `reasoning_content` if returned | `GET <base>/models` + manual registration |
| **Anthropic** | SSE (`POST /v1/messages`) | `x-api-key` + `anthropic-version` | `thinking_delta` content blocks | Curated/manual + `GET /v1/models` |
| **Google Gemini** | SSE (`POST /v1beta/models/{id}:streamGenerateContent?alt=sse`) | `x-goog-api-key` header | `thought` parts when returned | `GET /v1beta/models` |

## Adding a Future Provider (e.g., MLX, llama.cpp, DeepSeek, Mistral)
1. Add a `ProviderKind` case and default `ProviderCapabilities` in `ProviderIdentity.swift`.
2. Implement `InferenceProvider` (and `ModelCatalogProvider`) in `Synora/Providers/<Name>/`.
3. If it is a local process runtime, separately implement `RuntimeManager` in `Synora/Runtime/<Name>/` (ADR-0004).
4. Register the provider in `AppContainer` and add mocked streaming/error tests in `Tests/SynoraTests/InferenceStreamingTests.swift`.
