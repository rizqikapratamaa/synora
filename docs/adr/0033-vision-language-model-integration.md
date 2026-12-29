# ADR-0033: Vision-Language Model Integration

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Vision-language models (such as `qwen3-vl`, `qwen2.5vl`, `gemma3`, `minicpm-v`, `llava`, and cloud VLMs) vary in whether a given tag actually supports image input. Guessing vision support solely by model family name causes broken requests on text-only variants.

## Decision
Extend `OllamaProvider.fetchModels()` to inspect Ollama's official `POST /api/show` `capabilities` array (`"vision"`, `"tools"`, `"thinking"`) dynamically where available and label capability provenance accurately (`.runtimeReported` vs. `.estimated`). Prevent sending image attachments to models without declared vision support unless the user switches to a compatible vision model or chooses native OCR extraction instead. Include candidate local vision tags (`qwen3-vl:2b`, `qwen3-vl:4b`, `qwen3-vl:8b`, `qwen2.5vl:7b`, `minicpm-v:8b`) in the browsable local catalog without hardcoding a closed list.

## Alternatives Considered
1. **Allowing blind image submission to every Ollama model:** Rejected because text-only models fail or ignore images silently.

## Consequences
- Reliable vision capability negotiation and clear user feedback on modality mismatch.

## Implementation Implications
- Updated `OllamaProvider.swift`, `LocalModelCatalog.swift`, and `ChatViewModel.swift`.
