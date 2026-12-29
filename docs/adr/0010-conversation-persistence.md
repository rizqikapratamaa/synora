# ADR-0010: Conversation Persistence Strategy

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Synora must store conversations, messages, reasoning traces, inference metrics, generation settings, and cloud usage records locally with offline durability, searchability, zero cloud-sync dependency, backward-compatible schema upgrades, and deterministic unit testing under Swift 6.

## Decision
Use macOS's built-in native `SQLite3` (`libsqlite3`) wrapped in an actor-isolated `SQLiteDatabase` with WAL mode, foreign keys enabled, and explicit sequential `PRAGMA user_version` schema migrations (starting with `v1` core tables and `v2` adding conversation branches, model digest, and privacy classification columns). Store database files in `~/Library/Application Support/Synora/synora.sqlite`. Never store API credentials or model weight blobs in SQLite. Support temporary in-memory conversations that bypass persistence entirely.

## Alternatives Considered
1. **SwiftData:** Considered, but SwiftData schema migrations, background actor concurrency ergonomics, and deterministic headless testing in SwiftPM are heavier and more opaque than direct native SQLite3.
2. **Flat JSON files per conversation:** Rejected due to poor search scaling, partial-write corruption risks, and awkward migration paths.

## Consequences
- Zero external dependencies, tiny memory footprint, ACID transactions, instant `:memory:` test databases, and explicit testable migrations.
- Requires disciplined SQL schema versioning whenever columns/tables change.

## Implementation Implications
- `Synora/Core/Persistence/SQLiteDatabase.swift` manages schema versions and migrations.
- `ConversationRepository` and `UsageAccountingService` share `SQLiteDatabase`.
- Migration `v1 -> v2` is explicitly verified in `ConversationPersistenceTests`.
