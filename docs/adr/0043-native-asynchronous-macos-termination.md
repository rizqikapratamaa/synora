# ADR-0043: Native Asynchronous macOS Termination

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
The initial implementation used `applicationWillTerminate(_:)` with a main-thread `DispatchSemaphore` waiting up to 3 seconds. Blocking the main thread during `applicationWillTerminate` can deadlock `@MainActor` tasks, prevent UI progress updates, and fails to accommodate bounded asynchronous cleanup of subprocesses, SQLite WAL checkpoints, and active network streams.

## Decision
Integrate `ApplicationLifecycleCoordinator` with native AppKit deferred asynchronous termination via `@NSApplicationDelegateAdaptor(SynoraAppDelegate.self)`:
1. Implement `applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply`.
2. Return `.terminateLater` immediately when shutdown has not yet completed, keeping the main run loop responsive.
3. Launch an asynchronous `@MainActor` task calling `container.performApplicationShutdown()`.
4. If shutdown exceeds ~300 ms, present a lightweight non-blocking termination status HUD panel showing live stage messages (e.g. *"Finishing active operations…"*, *"Saving conversations…"*, *"Stopping local runtimes…"*, *"Verifying cleanup…"*).
5. Upon bounded completion (whether every resource stopped cleanly or the overall deadline elapsed), close the HUD and invoke `sender.reply(toApplicationShouldTerminate: true)` on the main actor.
6. Implement `applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool` returning `false` so closing windows with `⌘W` never triggers termination.
7. Duplicate termination requests (`⌘Q` pressed repeatedly or Dock + Menu Quit simultaneously) join the single active idempotent shutdown task and never spawn conflicting cleanup sequences.

## Alternatives Considered
1. **`applicationWillTerminate` with `DispatchSemaphore`:** Rejected due to main-thread blocking and potential `@MainActor` deadlock.
2. **SwiftUI `.onDisappear` / `scenePhase`:** Rejected because SwiftUI view/scene callbacks do not run reliably on `⌘Q` or provide deferred termination handshakes.

## Consequences
- Main thread stays responsive throughout shutdown, allowing `@MainActor` state persistence and status updates without deadlocks.
- Bounded deadline guarantees macOS termination is never hung indefinitely by an unresponsive subprocess.
