# Security Architecture & Threat Model

## Security Invariants

1. **Loopback-Only Managed Runtime:** Managed Ollama instances default to `127.0.0.1:11434`. Non-loopback bindings are rejected unless explicitly validated and authorized.
2. **Keychain-Only Credentials:** Cloud API keys are stored via `Security.framework` (`KeychainCredentialStore`) under `dev.synora.app.credentials` (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). Keys are never persisted in `UserDefaults`, SQLite, diagnostic logs, or exported conversations.
3. **Structured Subprocess Execution:** `Foundation.Process` invokes validated executable paths with explicit `arguments: [String]` arrays. Shell interpolation (`/bin/sh -c`) is never used.
4. **Input Validation (`InputValidator`):** Validates executable paths (absolute path, executable bit, no traversal), model names/tags, TCP ports (`1024...65535`), and custom endpoint URLs (HTTPS required for non-loopback cloud endpoints; TLS verification never disabled).
5. **Credential-Host Isolation:** Credentials are attached exclusively to their configured provider's validated endpoint; redirects or unrelated hosts never receive provider headers.
6. **Untrusted Model Output:** Markdown rendering converts model responses into native SwiftUI views only. Arbitrary HTML, JavaScript, or shell commands in model outputs are never executed.
7. **Redacted Diagnostics:** `RedactingLogger` strips Bearer tokens, `sk-*`, `sk-ant-*`, `AIza*`, `x-api-key`, and `Authorization` values before writing to the bounded in-memory log buffer or exported log files.
8. **Least Privilege:** No root/sudo privileges, no private Apple APIs, no disabling Gatekeeper or SIP.

## Basic Threat Model

| Threat | Mitigation | Residual Limitation |
|---|---|---|
| **Credential leakage** | Keychain storage, log redaction, excluded from SQLite/exports | Unsigned local builds may see Keychain ACL prompts on rebuild |
| **Malicious custom endpoints** | HTTPS enforcement for non-loopback endpoints, host validation, no TLS bypass | User-supplied HTTPS endpoints are trusted by user choice |
| **Prompt injection** | Model outputs treated strictly as text; no auto tool/command execution in Phases 1–4 | Future Phase 5 tool execution requires ADR-0023 permission boundaries |
| **Command injection** | Structured `Process.arguments`, executable path validation, zero shell invocation | Custom executable path relies on user-configured binary integrity |
| **Unauthorized process termination / PID reuse** | Explicit ownership tracking (`managedBySynora` vs. `externalAttachOnly`); `ManagedProcessRegistry` verifies `(pid, pbi_start_tvsec/tvusec, proc_pidpath)` before EVERY `SIGTERM`/`SIGKILL` signal and crash-recovery step; never uses `pkill`/`killall` and never kills PID `<= 1` or external processes | External services must be stopped via their own lifecycle mechanism; crash recovery runs on next launch (no permanent background daemon) |
| **Unauthorized cloud transmission** | Local-Only Mode hard gate + explicit local-to-cloud transfer authorization modal | User can explicitly authorize transfer when desired |
| **Unintended network exposure** | Loopback `127.0.0.1` binding by default for managed runtimes | External Ollama servers configured with `0.0.0.0` outside Synora retain their external binding |
| **Sensitive logging** | Bounded buffer, prompt/response content excluded from diagnostic logs, token redaction | Runtime stderr from external Ollama could theoretically log custom diagnostics |
| **Supply-chain dependencies** | Zero third-party runtime dependencies; native Apple frameworks only | Future dependencies require license & maintenance audit |
