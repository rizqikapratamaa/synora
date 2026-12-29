# Contributing to Synora

Thank you for your interest in contributing to **Synora**!

## Before You Start

1. Read [AGENTS.md](AGENTS.md) and [docs/architecture.md](docs/architecture.md).
2. Review relevant ADRs in [docs/adr/](docs/adr/) before altering architectural contracts.
3. Check [docs/design-system.md](docs/design-system.md) before adding or modifying UI components.
4. Review our [Code of Conduct](CODE_OF_CONDUCT.md).

## Development Setup

See [docs/development.md](docs/development.md) for prerequisites (macOS 14+, Xcode with Swift 6+) and commands:

```bash
swift build
swift test
./scripts/build-app.sh
```

## Pull Request Guidelines

- Keep changes focused, small, and reviewable.
- Follow Swift 6 strict concurrency; avoid `@unchecked Sendable` unless strictly justified and documented.
- Do not introduce third-party dependencies without discussing license compatibility (MIT-compatible) and maintenance status.
- Reuse components from `Synora/DesignSystem/` instead of creating feature-specific styles.
- Add unit tests using mocked HTTP/process abstractions (`Tests/SynoraTests/`). Tests must never download model weights or trigger billable cloud API calls.
- Update [docs/implementation-status.md](docs/implementation-status.md) and relevant ADRs if behavior or architecture changes.
- Use conventional commit messages where practical (e.g., `feat(ollama): add attach-only external server mode`, `fix(streaming): handle split SSE chunks`).

## License

By contributing to Synora, you agree that your contributions will be licensed under the MIT License (see [LICENSE](LICENSE)). Note that external runtimes (such as Ollama) and model weights retain their own licenses and are not governed by Synora's MIT license.
