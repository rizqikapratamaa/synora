# ADR-0020: Design System and Component Reuse

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Multi-screen desktop apps rapidly degrade into inconsistent padding, custom button chrome, and divergent empty/error states unless UI primitives are centralized early.

## Decision
Establish `Synora/DesignSystem/` (`SynoraTokens.swift`, `SynoraComponents.swift`, `MarkdownRenderer.swift`, `ComponentShowcaseView.swift`) built strictly on native macOS semantic colors, typography, and SF Symbols with full Light and Dark Mode support. Mandate via `AGENTS.md` that all features reuse and extend these shared primitives (buttons, status badges, metric cards, section headers, empty/error states, provenance tags, confirmation flows) instead of introducing ad-hoc feature styles.

## Alternatives Considered
1. **Per-feature SwiftUI styling:** Rejected due to visual drift and duplicated accessibility work.

## Consequences
- Cohesive native macOS craft across Chat, Overview, Models, Providers, Runtimes, Sessions, Resources, Usage, Logs, Settings, and MenuBarExtra.

## Implementation Implications
- Documented in `docs/design-system.md` with an interactive showcase accessible in Settings.
