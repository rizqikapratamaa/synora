# ADR-0041: Application-Owned Runtime Lifecycle

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Users expect a native macOS desktop AI workspace—like OrbStack for local containers—to stay lightweight when idle, initialize inference services lazily on demand, track everything it starts, and leave zero lingering background services once the user quits the app.

## Decision
Establish a strict application-owned resource lifecycle governed by a centralized `ApplicationLifecycleCoordinator`:
1. **Launch:** Restore conversations/preferences, discover runtimes/models, initialize lightweight monitoring, and run verified crash-orphan recovery. Never eagerly load models, allocate heavy GPU memory, activate the microphone, or start inference.
2. **Running:** Start managed local runtimes (`Ollama`, `llama.cpp`, `MLX`), models, proxies, and audio engines only when explicitly needed or requested. Register every owned resource with `ApplicationLifecycleCoordinator` and every owned subprocess with `ManagedProcessRegistry`.
3. **Window Close (`⌘W` / Close Button):** Closing the main window does NOT terminate Synora; the app stays reachable from the menu bar (`applicationShouldTerminateAfterLastWindowClosed` returns `false`), and managed resources follow configured idle/resource policies.
4. **Application Quit (`⌘Q` / Menu / Dock):** Initiates the complete 8-stage bounded shutdown sequence releasing all Synora-owned resources.
5. **Manual "Stop All Managed Resources":** Exposes an explicit in-app and menu-bar action that cancels active Synora operations and stops all owned runtimes, proxies, and audio services while keeping Synora open for subsequent lazy restart.

## Alternatives Considered
1. **Permanent Homebrew / launchd background services:** Rejected because leaving heavy local inference servers resident after quitting wastes Apple Silicon unified memory and violates user expectations.
2. **Decentralized `deinit` cleanup:** Rejected because Swift object deinitialization order is nondeterministic during app exit and cannot await async cleanup.

## Consequences
- Predictable memory footprint at launch and clean resource release on quit or manual stop.
- Installed model weights and conversation history persist across restarts without re-downloading.
