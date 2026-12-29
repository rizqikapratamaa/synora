# ADR-0016: Keychain Credential Storage

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Cloud providers use Bring Your Own Key (BYOK) API keys. Storing secrets in UserDefaults, plist files, SQLite databases, or diagnostic logs creates credential exposure risks via backups, crash reports, or exports.

## Decision
Abstract credential operations behind `CredentialStore` and implement `KeychainCredentialStore` using macOS Security framework (`SecItemAdd`, `SecItemCopyMatching`, `SecItemUpdate`, `SecItemDelete`) with `kSecClassGenericPassword`, scoped to service `dev.synora.app.credentials` and `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. Provide `InMemoryCredentialStore` strictly for unit tests. Never persist API keys in UserDefaults, SQLite, logs, or exports; redact authorization headers and key patterns in `RedactingLogger`.

## Alternatives Considered
1. **Encrypted local file with hardcoded key:** Rejected because hardcoded keys provide no real protection compared to OS-managed Keychain.

## Consequences
- Native macOS credential protection with clean testability.
- Requires documenting Keychain access prompts on unsigned local builds (see `docs/distribution.md`).

## Implementation Implications
- `Synora/Core/Security/CredentialStore.swift` and `Synora/Core/Networking/RedactingLogger.swift`.
