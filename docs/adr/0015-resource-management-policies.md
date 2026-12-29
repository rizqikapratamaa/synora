# ADR-0015: Resource Management Policies

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
16 GB unified-memory Apple Silicon laptops can swap heavily or experience severe UI lag if multiple large models remain loaded concurrently or context windows grow unchecked. Conversely, aggressive automatic unloading can thrash models repeatedly or break active inference.

## Decision
Provide configurable resource profiles, including an optional **Conservative (16 GB Apple Silicon)** profile (`OLLAMA_MAX_LOADED_MODELS=1`, `OLLAMA_NUM_PARALLEL=1`, `OLLAMA_CONTEXT_LENGTH=4096`, `OLLAMA_KEEP_ALIVE=60s`, memory pressure warnings, and opt-in idle model unloading). Enforce hysteresis (sustained high pressure over multiple samples), cooldown periods between unload actions, and strict protection against unloading any model with active Synora inference requests. Distinguish dynamic controls (`keep_alive` per request / manual unload) from restart-required server environment variables, and never silently alter externally managed runtime configurations.

## Alternatives Considered
1. **Always auto-unloading immediately on a single pressure spike:** Rejected due to load/unload thrashing and disruption of user work.

## Consequences
- Predictable memory behavior on 16 GB machines without surprising interruptions.

## Implementation Implications
- `Synora/Services/ResourceMonitoring/ResourcePolicyEngine.swift` implements pure, testable policy evaluation with cooldown and hysteresis state.
