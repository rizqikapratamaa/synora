# ADR-0049: External Runtime Attachment Boundaries and Migration

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Many developers already run Ollama via `Ollama.app`, `brew services start ollama`, or a terminal session. Synora must interoperate safely without hijacking or killing external processes, while making it obvious why those processes stay alive after Synora quits.

## Decision
Enforce strict attachment boundaries and provide an explicit migration workflow:
- Any healthy server already listening on the configured loopback port before Synora launches a managed process is classified as `externalAttachOnly`.
- Synora NEVER silently assumes ownership of, restarts, modifies environment variables for, or terminates an `externalAttachOnly` runtime during normal operation, **Stop All Managed Resources**, or `⌘Q` application quit.
- Both `ResourcesView` (Resource Ownership Dashboard) and `RuntimesView` MUST visibly disclose when an attached external runtime will continue consuming resources after Synora exits.
- Provide an explicit, user-initiated **Switch to Synora-Managed Mode** guidance workflow in `RuntimesView` explaining the supported mechanism to stop the external service (quit `Ollama.app`, run `brew services stop ollama`, or `Ctrl+C` in its terminal), followed by **Re-Scan & Start Managed** once the port is released.

## Alternatives Considered
1. **Silently stop external `ollama` on quit:** Rejected as destructive and disrespectful of user-managed services.
2. **Adopt an external PID as owned:** Rejected because Synora did not spawn it and cannot know what other clients depend on it.

## Consequences
- Zero unexpected interruption of external tools or background services.
- Users who want full OrbStack-style quit-to-zero behavior have a clear, authorized path to switch to Synora-managed mode.
