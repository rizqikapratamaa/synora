import SwiftUI

/// Primary native macOS `NavigationSplitView` workspace shell (Section 29).
public struct MainWorkspaceView: View {
    @Bindable var container: AppContainer
    @State private var renamingConversation: Conversation?
    @State private var renameDraft = ""

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(container: container) { conversation in
                renameDraft = conversation.title
                renamingConversation = conversation
            }
            .navigationSplitViewColumnWidth(min: 230, ideal: 256, max: 320)
        } detail: {
            ZStack {
                SynoraTokens.Colors.windowBackground.ignoresSafeArea()
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(container.selectedDestination)
                    .synoraTransition(.rise)
            }
            .synoraAnimation(.standard, value: container.selectedDestination)
        }
        .overlay { commandPalette }
        .sheet(item: $renamingConversation) { convo in
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
                Text("Rename chat").font(SynoraTokens.Typography.sectionTitle)
                TextField("Title", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { renamingConversation = nil }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        let target = convo
                        let title = renameDraft
                        renamingConversation = nil
                        Task { await container.chatViewModel.renameConversation(target, to: title) }
                    }
                    .buttonStyle(SynoraPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(SynoraTokens.Spacing.lg)
            .frame(width: 360)
        }
    }

    private var commandPalette: some View {
        ZStack(alignment: .top) {
            if container.isCommandPaletteVisible {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { container.isCommandPaletteVisible = false }
                    .accessibilityHidden(true)
                CommandPaletteView(container: container)
                    .padding(.top, SynoraTokens.Spacing.xxxl * 2)
                    .synoraTransition(.overlay)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .synoraAnimation(.standard, value: container.isCommandPaletteVisible)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch container.selectedDestination {
        case .chat:
            ChatWorkspaceView(container: container, viewModel: container.chatViewModel)
        case .voice:
            VoiceModeView(container: container)
        case .transcribe:
            TranscribeView(container: container, viewModel: container.transcribeViewModel)
        case .compare:
            CompareView(container: container, viewModel: container.compareViewModel)
        case .overview:
            OverviewView(container: container)
        case .models:
            ModelsView(container: container)
        case .providers:
            ProvidersView(container: container)
        case .runtimes:
            RuntimesView(container: container)
        case .sessions:
            SessionsView(container: container)
        case .benchmarks:
            BenchmarksView(container: container)
        case .orchestrate:
            OrchestrateView(container: container)
        case .resources:
            ResourcesView(container: container)
        case .usage:
            UsageView(container: container)
        case .logs:
            LogsView(container: container)
        case .settings:
            SettingsView(container: container)
        }
    }
}
