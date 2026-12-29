# ADR-0012: Reasoning Content Rendering

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Reasoning-capable models (e.g., Ollama `think` / `message.thinking`, Anthropic `thinking` content blocks, OpenRouter/OpenAI reasoning fields) return separate reasoning traces alongside final answers. Displaying raw protocol tags or conflating reasoning with verified facts degrades usability and trust.

## Decision
Stream reasoning content via dedicated `InferenceEvent.reasoningDelta` events, persist it separately in `Message.reasoningContent`, and render it in a dedicated collapsible Disclosure/Reasoning card above the final Markdown answer. Only expose reasoning controls when a model/provider declares reasoning support, strip raw protocol delimiters if normalized, never fabricate reasoning traces, and clearly label reasoning as model-generated content rather than verified facts.

## Alternatives Considered
1. **Concatenating reasoning inline with answer text:** Rejected because it clutters answers and breaks code/copy ergonomics.
2. **Hiding reasoning completely:** Rejected because developers rely on reasoning inspection for debugging and model evaluation.

## Consequences
- Clean separation of reasoning and answer text during streaming and in persisted history.
- Providers without reasoning output cleanly omit the section.

## Implementation Implications
- Handled in `OllamaProvider`, `AnthropicProvider`, `OpenAICompatibleProvider`, `Message.reasoningContent`, and `ReasoningDisclosureView` in `MarkdownRenderer.swift`.
