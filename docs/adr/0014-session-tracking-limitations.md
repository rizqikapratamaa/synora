# ADR-0014: Inference Session Tracking Limitations

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
A single Ollama server process can serve multiple conversations, external CLI tools, and IDEs simultaneously, and conversations do not map 1:1 to OS processes or loaded model instances.

## Decision
Explicitly separate Conversations, Synora-originated Inference Requests (`InferenceSessionTracker`), Runtime Server Processes, Model Runner Processes, Loaded Models (`/api/ps`), and External Clients. Directly track only requests originated by Synora in Phase 1–3. Clearly disclose in the Sessions UI that external clients communicating directly with Ollama are not individually visible unless routed through a future opt-in local proxy (disabled by default, Phase 4).

## Alternatives Considered
1. **Packet sniffing loopback traffic to inspect external clients:** Rejected as invasive, fragile, and requiring elevated privileges.

## Consequences
- Honest observability without privacy-invasive hacks or false claims.

## Implementation Implications
- `Synora/Services/SessionTracking/InferenceSessionTracker.swift` tracks Synora requests with bounded history and cancellation hooks.
