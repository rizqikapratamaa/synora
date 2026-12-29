# ADR-0019: Privacy-Aware Model Routing

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Users may eventually want Synora to recommend or route models based on network availability, local memory pressure, context size, capabilities, or budgets—without ever silently incurring API costs or leaking local data.

## Decision
Keep **Manual Selection** as the default routing mode. Implement `ModelRouter` as an opt-in advisory/routing service that evaluates local-only mode, network status, conversation privacy classification, capability requirements, context length, memory pressure, and budget warnings, returning an explicit `RoutingDecision` with human-readable reasons. Never silently fall back from a local model to a billable cloud provider without explicit user authorization.

## Alternatives Considered
1. **Automatic cloud fallback when local runtime is offline:** Rejected because it violates both privacy-first and no-hidden-billable-operations principles.

## Consequences
- Predictable, explainable routing decisions with hard privacy and cost guardrails.

## Implementation Implications
- `Synora/Services/Routing/ModelRouter.swift`.
