# ADR-0040: Screen Capture Permission Boundaries

- **Status:** Proposed (Guardrail for Future ScreenCaptureKit Integration)
- **Date:** 2026-12-29

## Context
Screenshot analysis is a high-value vision workflow, and users may eventually want direct in-app capture via `ScreenCaptureKit` in addition to clipboard paste, drag-and-drop, and file import.

## Decision
Support screenshot understanding immediately via clipboard paste (`⌘V`), drag-and-drop, and file import without requiring macOS Screen Recording permission. Defer direct `ScreenCaptureKit` capture to a later milestone under strict mandatory guardrails:
1. Request macOS Screen Recording permission only upon explicit user initiation.
2. Always preview the captured image before submission and allow cancellation/removal.
3. Never continuously capture the screen in the background.
4. Never transmit screenshots to cloud providers without explicit authorization.
5. Never treat vision analysis as authorization for OS UI automation or computer control.

## Alternatives Considered
1. **Continuous background screen indexing:** Rejected as a severe privacy violation.

## Consequences
- Zero invasive Screen Recording prompts on launch while delivering complete screenshot understanding via paste, drag-and-drop, and import.

## Implementation Implications
- Clipboard paste, drag-and-drop, OCR, and vision analysis implemented in `ChatWorkspaceView` and `ImageProcessingService`.
