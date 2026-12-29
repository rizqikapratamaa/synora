# ADR-0021: Testing and Continuous Integration Strategy

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora interacts with local subprocesses, HTTP streaming endpoints, macOS Keychain, and SQLite databases. Tests must run reliably in CI and on developer machines without requiring Ollama installation, multi-GB model downloads, or billable cloud API keys.

## Decision
Use Swift Testing (`import Testing`) in `Tests/SynoraTests/` backed by deterministic abstractions (`HTTPClientProtocol`, `ProcessLauncher`, `CredentialStore`, in-memory SQLite `:memory:`). Configure GitHub Actions CI (`.github/workflows/ci.yml`) on `macos-15` (Apple Silicon runner) to run `swift build` and `swift test` on pushes and pull requests. Isolate any future real-runtime or live-cloud integration tests behind explicit opt-in environment flags so they never run automatically.

## Alternatives Considered
1. **Running live Ollama pulls in CI:** Rejected as slow, flaky, and bandwidth-intensive.

## Consequences
- Fast, deterministic, zero-cost unit and state-machine test coverage across all subsystems.
- Real-runtime behavior must still be documented honestly as verified only when tested against a live Ollama installation.

## Implementation Implications
- `Tests/SynoraTests/` and `.github/workflows/ci.yml`.
