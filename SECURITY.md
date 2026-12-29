# Security Policy

## Reporting a Vulnerability

Please **do not** report security vulnerabilities through public GitHub issues.

Instead, report vulnerabilities privately to the project maintainers using GitHub Security Advisories (Private Vulnerability Reporting) on the `synora` repository, or contact the repository owner directly.

Please include:
- A description of the vulnerability and its potential impact.
- Steps to reproduce or a proof of concept.
- The affected Synora version, macOS version, and runtime version (if applicable).

We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.

## Security Boundaries

Synora's security model and threat model are documented in [docs/security.md](docs/security.md) and [docs/privacy.md](docs/privacy.md). Key invariants include:

- API keys are stored exclusively in macOS Keychain, never in UserDefaults, SQLite, logs, or exports.
- Managed local runtimes bind to loopback (`127.0.0.1`) by default.
- External subprocesses are launched using structured `Foundation.Process` argument arrays, never shell interpolation.
- Local conversation content is never silently transmitted to cloud providers.
- Model responses are rendered as untrusted text and never executed as HTML, JavaScript, or shell commands.
