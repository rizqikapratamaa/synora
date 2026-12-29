import AppKit
import SwiftUI
import SynoraCore

@main
struct SynoraApp: App {
    @NSApplicationDelegateAdaptor(SynoraAppDelegate.self) private var appDelegate
    @State private var container = AppContainer.makeLive()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup("Synora", id: "main-workspace") {
            MainWorkspaceView(container: container)
                .frame(minWidth: 960, minHeight: 640)
                .synoraEnvironment()
                .task {
                    appDelegate.container = container
                    await container.bootstrap()
                }
                .onChange(of: scenePhase) { _, phase in
                    container.setApplicationActive(phase == .active)
                }
        }
        .defaultSize(width: 1220, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    container.startChat(temporary: false)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Temporary Chat") {
                    container.startChat(temporary: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            SidebarCommands()

            CommandMenu("Go") {
                Button("Command Palette…") {
                    container.isCommandPaletteVisible.toggle()
                }
                .keyboardShortcut("k", modifiers: [.command])

                ForEach(NavigationGroup.allCases) { group in
                    Section(group.rawValue) {
                        ForEach(group.destinations) { destination in
                            Button(destination.rawValue) { container.selectedDestination = destination }
                        }
                    }
                }
            }

            CommandGroup(after: .appSettings) {
                Divider()
                Button("Stop All Managed Resources") {
                    Task { _ = await container.stopAllManagedResources() }
                }
                .disabled(container.isStoppingManagedResources)
            }
        }

        MenuBarExtra("Synora", systemImage: container.runtimeState.isRunning ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle") {
            MenuBarContentView(container: container)
                .synoraEnvironment()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(container: container)
                .frame(minWidth: 680, minHeight: 480)
                .synoraEnvironment()
        }
    }
}

/// Native macOS asynchronous termination delegate (ADR-0042, ADR-0043).
/// - Closing windows (`⌘W` / red button) keeps Synora alive in the menu bar.
/// - Quitting (`⌘Q`, App menu Quit, Dock Quit, system shutdown) defers termination via `.terminateLater`,
///   executes the bounded 8-stage `ApplicationLifecycleCoordinator` sequence without blocking the main thread,
///   presents a lightweight status HUD if cleanup takes > 300ms, and replies `true` upon completion.
@MainActor
final class SynoraAppDelegate: NSObject, NSApplicationDelegate {
    weak var container: AppContainer?
    private var isPerformingTermination = false
    private var hasCompletedTermination = false
    private var shutdownHUDPanel: NSPanel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if hasCompletedTermination {
            return .terminateNow
        }
        guard let container else {
            return .terminateNow
        }
        if isPerformingTermination {
            // Idempotent: duplicate quit requests join the already-running bounded shutdown sequence.
            return .terminateLater
        }

        // Optional confirmation ONLY when configured AND an active operation would be interrupted (Section 15).
        if container.runtimeConfig.shutdownPolicy == .askBeforeQuitting
            && container.hasActiveOperationsRequiringQuitConfirmation {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Quit Synora and Stop Active Operations?"
            alert.informativeText = "Active inference, downloads, or recordings will be safely cancelled, partial responses saved as interrupted, and all Synora-managed local runtimes stopped."
            alert.addButton(withTitle: "Quit & Stop All")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn {
                return .terminateCancel
            }
        }

        isPerformingTermination = true

        Task { @MainActor [weak self] in
            guard let self else {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }

            // Show lightweight status HUD only if shutdown takes > 300ms so fast idle quits feel instant.
            let hudTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, !self.hasCompletedTermination else { return }
                self.presentShutdownHUD(container: container)
            }

            _ = await container.performApplicationShutdown()

            hudTimer.cancel()
            self.dismissShutdownHUD()
            self.hasCompletedTermination = true
            self.isPerformingTermination = false
            sender.reply(toApplicationShouldTerminate: true)
        }

        return .terminateLater
    }

    private func presentShutdownHUD(container: AppContainer) {
        guard shutdownHUDPanel == nil else { return }
        let hosting = NSHostingView(rootView: ShutdownProgressHUDView(container: container))
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 112),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.contentView = hosting
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.shutdownHUDPanel = panel
    }

    private func dismissShutdownHUD() {
        shutdownHUDPanel?.orderOut(nil)
        shutdownHUDPanel = nil
    }
}

private struct ShutdownProgressHUDView: View {
    @Bindable var container: AppContainer

    var body: some View {
        HStack(spacing: SynoraTokens.Spacing.md) {
            ProgressView()
                .controlSize(.regular)
            VStack(alignment: .leading, spacing: 4) {
                Text("Quitting Synora…")
                    .font(SynoraTokens.Typography.cardTitle)
                Text(container.shutdownStageMessage ?? "Stopping Synora-managed resources…")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: 340)
    }
}
