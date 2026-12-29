# Synora Design System

Synora maintains a single centralized design system in `Synora/DesignSystem/` to ensure native macOS polish, accessibility, Light/Dark Mode parity, and zero visual drift across features.

The visual direction and motion rules are recorded in [ADR-0051](adr/0051-workspace-redesign-and-motion-system.md).

## Files
- [Synora/DesignSystem/SynoraTokens.swift](../Synora/DesignSystem/SynoraTokens.swift) — Palette, spacing, radii, sizes, type roles and animation curves.
- [Synora/DesignSystem/SynoraMotion.swift](../Synora/DesignSystem/SynoraMotion.swift) — Motion roles, transitions, Reduce Motion handling and window visibility.
- [Synora/DesignSystem/SynoraComponents.swift](../Synora/DesignSystem/SynoraComponents.swift) — Reusable primitives.
- [Synora/DesignSystem/MultimodalComponents.swift](../Synora/DesignSystem/MultimodalComponents.swift) — Microphone, audio level, recording and voice state controls.
- [Synora/DesignSystem/MarkdownRenderer.swift](../Synora/DesignSystem/MarkdownRenderer.swift) — Native SwiftUI Markdown, copyable code blocks, tables and reasoning disclosures.
- [Synora/DesignSystem/ComponentShowcaseView.swift](../Synora/DesignSystem/ComponentShowcaseView.swift) — Interactive catalog in **Settings → Design System**.

## Design Tokens
- **Spacing:** `xxxs` (2), `xxs` (4), `xs` (6), `sm` (8), `md` (12), `lg` (16), `xl` (20), `xxl` (24), `xxxl` (32).
- **Corner radii:** `badge` (6), `control` (8), `card` (14), `bubble` (16), `panel` (20).
- **Type:** SF Pro text styles, plus `reading` (14 pt) for messages. Metrics use monospaced digits. Size symbols with `Typography.icon(_:)`.

| Color | Light | Dark | Meaning |
|---|---|---|---|
| `accent` | `6B3FD4` | `C3B1FF` | Logo violet: selection and primary actions |
| `localBadge` | `0B6E69` | `5CCFC4` | Runs on this Mac |
| `cloudBadge` | `0B66A8` | `62B8F0` | Leaves this Mac |
| `success` | `2A6E35` | `86D694` | Healthy or complete |
| `warning` | `8A4500` | `FFB35C` | Needs attention |
| `danger` | `B82828` | `FF8A80` | Errors and destructive actions |
| `info` | `4A5878` | `AEBBD3` | Neutral information |

Each color also has stronger Increase Contrast values. `DesignSystemTests` checks contrast for all of them, and checks that accent, local and cloud stay visibly different from each other.

## Motion
| Role | Curve | Use for |
|---|---|---|
| `quick` | 150 ms ease-out | Hover, press, small fades |
| `standard` | Spring, response 0.30 | Navigation, messages, panels, disclosure |
| `emphasized` | Spring, response 0.38 | A control changing identity, such as Send to Stop |

- Use `synoraAnimation(_:value:)`, `withSynoraAnimation(_:)`, `synoraTransition(_:)` and, for changing icons, `synoraSymbolTransition()`. Do not call `.animation` or `withAnimation` directly in feature views.
- With Reduce Motion, positions change instantly and only fades remain.
- Repeating effects must check `synoraWindowIsVisible` and run only while work is in progress.

## Core Reusable Components
- **Buttons:** `SynoraPrimaryButtonStyle`, `SynoraSecondaryButtonStyle`, `SynoraDestructiveButtonStyle`, `SynoraGhostButtonStyle`, `SynoraIconButton`, `SynoraCopyButton`, `SynoraSendButton`.
- **Text entry:** `SynoraGrowingTextEditor`.
- **Status and provenance:** `StatusBadge`, `CapabilityBadge`, `LocationLabel`, `ProvenanceTag` (`Measured`, `Provider`, `Runtime`, `Estimated`, `Unavailable`).
- **Rows and search:** `SynoraRow` with `SynoraSelectionHighlight` (sidebar and Command Palette), `SynoraSearchField`.
- **Activity:** `StreamingIndicator`, `SkeletonBlock` (real loading only, never for unavailable data).
- **Layout:** `SectionHeader`, `MetricCard`, `SurfaceCard`, `synoraPanel()`, `synoraElevation(_:)`, `EmptyStateView`, `ErrorBanner`, `SynoraNotice` (one line about a limit or a choice).
- **Chat:** `MarkdownMessageView`, `CodeBlockView`, `ReasoningDisclosureView`.

## App Shell
Code lives in `Synora/Features/Navigation/`.

- **Navigation:** every `WorkspaceDestination` belongs to one `NavigationGroup`. Only Create is open by default. Going to a screen opens its group, and a closed group shows its most urgent warning in its header.
- **Status:** `ShellStatus` is the only source for the footer and sidebar warnings. It covers all runtimes, not only Ollama.
- **Lists:** custom lists use `.keyboardList(…)`. Arrow keys move a focus ring and Return opens the row. Moving never opens a chat, because opening another chat stops a reply in progress.
- **Command Palette:** add a screen's search words in `WorkspaceDestination.searchKeywords`. Every result goes through `AppContainer.perform(_:)`, so a cloud model still triggers the consent dialog, and Local-Only Mode hides cloud models.
- **Streaming:** shell views read `ChatViewModel.activeConversationID`, never `activeConversation`, so streamed text does not redraw the sidebar.

## Chat
Code lives in `Synora/Features/Chat/`.

- **Streaming:** `StreamingReply` holds the text being written, and only `ChatMessageBody` reads it. Everything else reads finished messages. To save or export during a reply, use `ChatViewModel.activeConversationSnapshot`.
- **Scrolling:** the transcript follows a reply until the reader scrolls up. Only a real scroll by the reader changes that, because the lazy list also moves its content when it corrects its estimated height. Following is not animated: a scroll animation still running when the next text arrives leaves the newest line off screen.
- **Activity:** `StreamingIndicator` moves while the reply is empty and stays still once text appears. The continuous symbol effect cost about 5 points of CPU in the streaming benchmark.
- **Composer:** the line under it always says where the next message goes.
- **Model selector:** every choice goes through `ChatViewModel`, so changing a local chat to a cloud model shows the consent dialog.
- **Focus in search fields:** pass a focus binding to `SynoraSearchField(_:text:focus:)`. Applying `.focused` to the whole component does not focus its text field.

## Voice, Transcribe and Compare
Code lives in `Synora/Features/Voice/`, `Transcribe/` and `Compare/`.

- **Shared pieces:** `ModelPickerButton`, `SynoraChoiceLabel`, `synoraComposerSurface(isFocused:)` and `synoraDropHint(_:isVisible:)`. `SpeechEngine` pairs an engine with a model it understands.
- **`VoiceOrb`:** the ring means something in every state. It shows microphone levels while listening, a sweep while working, and speech progress while speaking. It is still at rest.
- **Live readings:** views that read microphone levels or playback position are small and separate, so ten readings a second do not redraw the page. The ring moves in Core Animation. Doing the same in SwiftUI redrew on every display frame and used 15–20% of a core while recording, against about 6.5% now (release build, sample levels, window covered by other windows).
- **`VoiceStage`:** decides the title, hint and orb action for each state. The orb never opens the microphone while a reply is on its way.
- **Cloud audio:** Voice, Transcribe and chat dictation ask before any recording leaves this Mac. Pass the speech engine when a recording starts, never when it ends.
- **Transcribe progress:** shows elapsed time, not a percentage, because the engines do not report one.
- **Compare:** only speed and first token are judged, and only when both sides have a value.
- **`SynoraNotice`:** its text must not use `fixedSize`. At the narrowest measured width that made the window content taller than the window.

## Rules for Contributors
1. Inspect `SynoraComponents.swift` before building any new UI element.
2. Extend shared components instead of writing feature-specific cards, buttons, or headers.
3. Never expose controls for unimplemented features.
4. Provide explicit `.accessibilityLabel` and `.accessibilityHint` values on icon-only controls.
5. Use teal and blue only for local and cloud, always with a symbol and words.
6. Do not write literal colors, radii, font sizes or animation curves in feature views.
7. Apply `.synoraEnvironment()` once at the root of every window.
