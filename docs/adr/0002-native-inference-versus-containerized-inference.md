# ADR-0002: Native Inference Versus Containerized Inference

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Local LLM inference on Apple Silicon depends heavily on Metal GPU acceleration and unified memory bandwidth. Containerized Linux runtimes (e.g., Docker Desktop on macOS) run inside a Linux VM without native Metal pass-through and introduce VM memory overhead.

## Decision
Run local inference engines natively on macOS (starting with native Ollama) and never require Docker or virtualization for local inference. Synora orchestrates native runtimes rather than embedding a custom inference engine.

## Alternatives Considered
1. **Docker-hosted Ollama / Open WebUI:** Rejected because Linux VMs on macOS cannot leverage Metal acceleration natively and consume substantial fixed RAM.
2. **Bundling a custom C++/Metal engine inside Synora:** Rejected for initial phases due to maintenance burden and duplicate binary size; future phases may add MLX or `llama.cpp` adapters cleanly.

## Consequences
- Preserves full Apple Silicon Metal acceleration and zero VM overhead.
- Users install Ollama natively (via Homebrew or Ollama.app), and Synora discovers and manages or attaches to it.

## Implementation Implications
- `OllamaDiscovery` detects native executables (`/opt/homebrew/bin/ollama`, `/usr/local/bin/ollama`, `PATH`, `/Applications/Ollama.app`, or user-configured path).
- No Docker CLI calls or container dependencies exist in the codebase.
