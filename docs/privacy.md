# Privacy Architecture

## Core Privacy Commitments

- **Zero mandatory telemetry:** Synora collects no analytics, crash uploads, or usage beacons.
- **Zero accounts or Synora backend:** All state lives locally on the user's Mac.
- **Offline local workflows:** After Ollama and local models are installed, Synora operates with zero internet connectivity.
- **Strict Local-Only Mode:** Enabling Local-Only Mode in Settings or the toolbar unconditionally blocks cloud inference requests and cloud catalog fetches.
- **Local-to-Cloud Consent Gate (ADR-0018):** Switching an existing `.localOnly` conversation to a cloud model requires explicit user confirmation before transmitting local history externally.
- **Temporary Conversations:** Users can open ephemeral conversations that exist solely in memory and are never written to SQLite.

## Local Storage Locations

| Data | Location | Contents |
|---|---|---|
| Conversation & usage database | `~/Library/Application Support/Synora/synora.sqlite` | Conversations, messages, reasoning traces, metrics, usage totals (no API keys, no model weights) |
| Preferences | macOS `UserDefaults` (`dev.synora.app`) | UI preferences, runtime host/port/env settings, resource profile, favorites |
| Cloud API credentials | macOS Keychain (`dev.synora.app.credentials`) | BYOK provider API keys |
| Process ownership journal | `~/Library/Application Support/Synora/managed-processes.json` | Active Synora-owned PID, creation timestamp, executable path, and port for crash-orphan recovery (no prompts, no credentials, cleared on clean shutdown) |
| External attachments | `~/Library/Application Support/Synora/Attachments/` | Reference-counted multimodal image/document attachments (branch-safe pruning; raw microphone audio is never persisted by default) |
| Diagnostic logs | In-memory bounded ring buffer (500 entries) | Redacted operational events; not persisted to disk unless explicitly exported |

Users can export conversations (Markdown or JSON), delete individual conversations, or clear all stored conversation history with confirmation from **Settings → Storage & Data**.
