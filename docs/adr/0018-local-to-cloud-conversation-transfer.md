# ADR-0018: Local-to-Cloud Conversation Transfer Authorization

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Switching models within a single conversation is a signature Synora workflow, but switching an existing local conversation to a cloud provider would transmit previously private local messages over the internet to a third-party API.

## Decision
Track each conversation's `PrivacyClassification` (`localOnly`, `cloudAuthorized`, `cloudOrigin`). Whenever a user selects a cloud model for a conversation that has `.localOnly` history (containing at least one message), intercept the switch/send and require explicit, affirmative user consent via a confirmation dialog explaining which provider and endpoint will receive the conversation history. In strict **Local-Only Mode**, block all cloud switches and cloud inference requests unconditionally.

## Alternatives Considered
1. **Allow silent switching with a subtle badge:** Rejected as a violation of privacy-first principles.

## Consequences
- Zero accidental exfiltration of private local conversations to cloud APIs.

## Implementation Implications
- Enforced both in `ModelRouter` (domain/service layer) and `ChatViewModel` (UI confirmation gate).
