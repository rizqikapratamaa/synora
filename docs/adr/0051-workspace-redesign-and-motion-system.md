# ADR-0051: Workspace Redesign, Semantic Palette and Motion System

- **Status:** Accepted
- **Date:** 2026-12-29
- **Extends:** ADR-0020 (Design System and Component Reuse). Its reuse mandate stands. This ADR replaces its choice of stock macOS semantic colors.

## Context
Synora works, but it looks like default AppKit: a flat list of 15 destinations, stock blue controls, almost no motion and no Reduce Motion handling. Blue also carried several meanings (accent, info, cloud), so it could not signal where a request goes, which is the most important fact in a local-first app.

## Decision
1. **Location is the signature.** Local is teal with a laptop symbol, cloud is blue with a cloud symbol, and both always appear with words. Neither color is used for anything else.
2. **One accent.** Violet from the Synora logo marks selection and primary actions only. (Amended 2026-12-29, before release: the first draft used mulberry. It changed when the logo was added, and the cloud blue moved toward sky blue to stay distinct from violet.)
3. **Explicit palette.** `SynoraPalette` defines hex values for Light, Dark and both Increase Contrast appearances. Unit tests require 4.5:1 for text on every surface and badge tint, and 6:1 with Increase Contrast, plus a minimum perceptual distance between accent, local and cloud. Violet and blue can still look alike to people with red-green color blindness, which is why location always carries a symbol and words.
4. **Depth without borders.** Cards separate by fill. Only elements that float cast a shadow (`synoraElevation`), and overlays (`synoraPanel`) become opaque with Reduce Transparency. Increase Contrast adds borders back.
5. **Three motion roles.** `quick` (150 ms), `standard` and `emphasized` springs, applied through `synoraAnimation`, `withSynoraAnimation` and `synoraTransition`. With Reduce Motion, positions change instantly and only fades remain.
6. **Looping effects are conditional.** They run only while work is in progress and stop when the window is hidden, minimized or fully covered (`synoraWindowIsVisible`, driven by window occlusion events).
7. **Presentation only.** Providers, runtime lifecycle, persistence and security behavior do not change. Streaming text will be isolated from the message list inside `ChatViewModel` so that a token update does not redraw the conversation.

Delivery is phased: tokens, motion and components; app shell and Command Palette; chat; Voice, Transcribe and Compare; remaining screens. [implementation-status.md](../implementation-status.md) records what has shipped.

## Alternatives Considered
1. **Keep stock semantic colors:** Rejected. They follow the user's accent color, so the app could not reserve a color for local or cloud.
2. **A third-party animation or component library:** Rejected (AGENTS.md rule 17). SwiftUI covers these needs.
3. **Require the newest macOS materials:** Rejected. The deployment target stays macOS 14, and newer APIs are optional enhancements behind `if #available`.

## Consequences
- Synora no longer follows the system accent color for its own controls.
- Existing screens adopt the new look through unchanged component APIs before they are redesigned individually.
- The planned custom sidebar must provide the arrow-key navigation and VoiceOver behavior that the native list gives for free.

## Implementation Implications
- New files: `SynoraMotion.swift` and `Tests/SynoraTests/DesignSystemTests.swift`.
- Every window root applies `.synoraEnvironment()`.
- Feature views must not contain literal colors, radii, font sizes or animation curves.
