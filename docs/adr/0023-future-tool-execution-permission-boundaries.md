# ADR-0023: Future Tool Execution Permission Boundaries

- **Status:** Proposed (Architectural Guardrail for Phase 5)
- **Date:** 2026-12-29

## Context
Synora's long-term vision includes tool calling, MCP integration, local RAG, and permission-controlled agentic workflows. Untrusted model outputs can contain prompt injections attempting unauthorized file access, shell execution, network exfiltration, or credential theft.

## Decision
Defer autonomous tool execution until Phase 5 and establish mandatory capability-based permission boundaries beforehand:
1. Model responses are always treated as untrusted data; Phases 1–4 never execute code, HTML, JS, or commands from model output.
2. Future tool invocations MUST declare explicit capability scopes (`fileRead(paths:)`, `fileWrite(paths:)`, `network(hosts:)`, `process(executable:)`) and require per-action or scoped user approval before execution.
3. API credentials in `CredentialStore` MUST NEVER be exposed to model prompts or tool execution environments.
4. Destructive actions require explicit confirmation and audit logging.

## Alternatives Considered
1. **Adding unrestricted shell/file tools in Phase 1:** Rejected as an unacceptable security risk that undermines core product stability.

## Consequences
- Safe, predictable extensibility points (`InferenceEvent.toolCallDelta`, `ModelCapabilities.supportsToolCalling`) exist in the domain layer without exposing unsafe execution surfaces.

## Implementation Implications
- `ToolPermissionPolicy` placeholder contract is documented in `docs/security.md`; no tool execution runtime is enabled in the current release.
