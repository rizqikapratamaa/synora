# ADR-0039: Global Voice Dictation Permission Boundaries

- **Status:** Proposed (Guardrail for Future Global Shortcut Injection)
- **Date:** 2026-12-29

## Context
Global voice dictation triggered from outside Synora can copy transcriptions to the clipboard safely without elevated permissions, whereas automatically typing text into another focused macOS application requires macOS Accessibility (`AXIsProcessTrusted`) permission and carries keylogging perception risks.

## Decision
Keep global dictation **disabled by default**. Support safe menu-bar push-to-talk dictation that copies transcriptions to the clipboard without requesting Accessibility permissions. Any future optional auto-insertion into external applications MUST require explicit opt-in, check `AXIsProcessTrusted` only when enabled, never silently inject keystrokes, and never monitor unrelated keyboard events.

## Alternatives Considered
1. **Installing a global CGEventTap keylogger on launch:** Rejected as an unacceptable security and privacy violation.

## Consequences
- Safe menu-bar quick dictation today without invasive permissions; strict boundary for future global insertion.

## Implementation Implications
- Menu bar quick-dictate controls copy/route safely into Synora without global keystroke monitoring.
