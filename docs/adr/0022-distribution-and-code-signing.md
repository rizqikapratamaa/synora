# ADR-0022: Distribution, Code Signing, and Sandboxing Trade-Offs

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora discovers and launches external native executables (such as Homebrew-installed `/opt/homebrew/bin/ollama`) and inspects runtime/runner processes via `libproc`. macOS App Sandbox restricts spawning arbitrary user-installed binaries and inspecting external PIDs.

## Decision
Target direct open-source distribution via GitHub Releases (DMG) and Homebrew Cask (outside the Mac App Store) without App Sandbox restrictions that would break native Ollama discovery/process management, while still adhering strictly to least-privilege security (no root, no private APIs, no Gatekeeper/SIP tampering, loopback binding, validated paths, Keychain credentials). Support unsigned/ad-hoc signed local builds via `scripts/build-app.sh` and document Developer ID signing and Apple notarization prerequisites for future official releases without fabricating signing identities.

## Alternatives Considered
1. **Mac App Store sandboxed distribution:** Rejected for initial releases because App Sandbox blocks spawning Homebrew `ollama` binaries and reading external process stats.

## Consequences
- Full compatibility with Homebrew and `Ollama.app` installations.
- Official public binaries will require an Apple Developer ID certificate and notarization before release.

## Implementation Implications
- Documented in `docs/distribution.md` and `scripts/build-app.sh`.
