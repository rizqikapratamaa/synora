# ADR-0006: Unified Memory and Resource Monitoring

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Apple Silicon Macs use unified memory shared between CPU and GPU. Many generic monitoring tools falsely separate "RAM" and "VRAM", double-count memory, use private Apple APIs, require root privileges, or poll aggressively enough to waste CPU and battery.

## Decision
Use only public, unprivileged macOS APIs: `host_statistics64` (`HOST_VM_INFO64`), `host_processor_info`/`HOST_CPU_LOAD_INFO`, `sysctl` (`hw.memsize`, `hw.ncpu`, `machdep.cpu.brand_string`, `vm.swapusage`, `kern.memorystatus_vm_pressure_level`), `FileManager` volume attributes, and `libproc` (`proc_listallpids`, `proc_pidinfo`, `proc_pidpath`). Represent Apple Silicon memory as a single unified pool, tag every metric with explicit provenance (`measured`, `runtimeReported`, `estimated`, `unavailable`), report GPU utilization as `unavailable` when no stable unprivileged public API provides it, use adaptive polling (faster when foregrounded/active, slower when backgrounded or idle), and retain bounded ring-buffer history.

## Alternatives Considered
1. **Private `IOReport` / `powermetrics` with `sudo`:** Rejected because Synora must never require administrator privileges or private APIs.
2. **Estimating fake GPU percentages from CPU load:** Rejected as fabricated telemetry.

## Consequences
- Honest, unprivileged, sandbox-friendly resource telemetry with minimal overhead.
- GPU utilization is honestly marked unavailable until a documented, unprivileged public API is verified.

## Implementation Implications
- Implemented in `Synora/Services/ResourceMonitoring/SystemResourceMonitor.swift`.
- Historical buffer capped (e.g., 120 samples).
