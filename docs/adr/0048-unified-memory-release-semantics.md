# ADR-0048: Unified Memory Release Semantics on Apple Silicon

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Apple Silicon Macs share a single unified memory pool between CPU, GPU (Metal), ANE, and macOS file/compressed caches. Users sometimes expect Activity Monitor's "Memory Used" to drop instantly to the exact pre-launch byte count after quitting an AI app.

## Decision
Define honest, technically accurate unified memory release semantics:
- On quit (or **Stop All Managed Resources**), Synora releases all application-owned in-memory references (caches, audio buffers, Core ML / speech references, image buffers) and terminates all Synora-owned runtime servers and verified model runners holding model weights and KV caches.
- Synora MUST NOT execute privileged memory-purge commands (`purge`, `sudo`), manipulate OS caches, or terminate unrelated processes to produce artificially low memory readings.
- Synora MUST NOT guarantee that Activity Monitor will instantaneously return to exact pre-launch memory figures, because macOS intentionally retains reclaimable file caches, compressed pages, and shared framework mappings until memory pressure requires reclamation.
- The mandatory acceptance criterion for memory cleanup is **ownership release**: zero Synora-owned inference processes, runners, buffers, or sockets remain active after termination, making all associated unified memory immediately reclaimable by macOS.

## Alternatives Considered
1. **Shelling out to `purge`:** Rejected; requires administrator privileges, degrades OS responsiveness, and falsifies real memory behavior.

## Consequences
- Clear, truthful reporting in UI, docs, and verification reports separating Synora-owned process RSS release from OS-managed reclaimable caches.
