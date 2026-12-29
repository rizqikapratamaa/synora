import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The chat screen: transcript, composer and inspector, plus the dialogs they open.
public struct ChatWorkspaceView: View {
    @Bindable var container: AppContainer
    @Bindable var viewModel: ChatViewModel

    @State private var editingMessage: ChatMessage?
    @State private var pendingPDF: PendingPDF?
    @State private var isDropTargeted = false
    @State private var showExportAlert = false
    @State private var exportStatusText = ""

    private struct PendingPDF: Identifiable {
        let id = UUID()
        let info: PDFInspectionInfo
    }

    public init(container: AppContainer, viewModel: ChatViewModel) {
        self.container = container
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if let message = viewModel.errorMessage {
                    ErrorBanner(
                        title: "Something needs your attention",
                        message: message,
                        onRetry: viewModel.activeConversation.messages.last?.role == .user ? { viewModel.regenerateLastResponse() } : nil,
                        onDismiss: { viewModel.errorMessage = nil }
                    )
                    .frame(maxWidth: SynoraTokens.Size.readingWidth)
                    .padding(.horizontal, SynoraTokens.Spacing.xxl)
                    .padding(.top, SynoraTokens.Spacing.sm)
                }
                if viewModel.activeConversation.messages.isEmpty {
                    emptyChat
                } else {
                    ChatTranscriptView(container: container, viewModel: viewModel) { editingMessage = $0 }
                }
                ChatComposerView(container: container, viewModel: viewModel, onPickImages: pickImages, onPickPDF: pickPDF)
            }
            .synoraDropHint("Drop images or a PDF", isVisible: isDropTargeted)
            .synoraAnimation(.standard, value: viewModel.errorMessage)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)

            if viewModel.showInspector {
                HStack(spacing: 0) {
                    Divider()
                    ChatInspectorView(container: container, viewModel: viewModel)
                }
                .synoraTransition(.slide(.trailing))
            }
        }
        .synoraAnimation(.standard, value: viewModel.showInspector)
        .navigationTitle(viewModel.activeConversation.title)
        .toolbar { chatToolbar }
        .sheet(item: $editingMessage) { EditMessageSheet(message: $0, viewModel: viewModel) }
        .sheet(item: $pendingPDF) { PDFImportSheet(info: $0.info, viewModel: viewModel) }
        .cloudTransferConsent(viewModel)
        .cloudDictationConsent(viewModel)
        .alert("Export Complete", isPresented: $showExportAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportStatusText)
        }
    }

    // MARK: - Empty chat

    @ViewBuilder
    private var emptyChat: some View {
        if let model = viewModel.selectedModelDescriptor {
            EmptyStateView(
                symbol: viewModel.activeConversation.isTemporary ? "eye.slash" : "bubble.left.and.text.bubble.right",
                title: viewModel.activeConversation.isTemporary ? "Temporary chat" : "What are you working on?",
                message: viewModel.activeConversation.isTemporary
                    ? "This chat is never saved. It disappears when you open another one."
                    : model.executionLocation == .local
                        ? "\(model.displayName) runs on this Mac. Synora asks before sending a local chat to a cloud model."
                        : "Messages in this chat go to \(model.providerName)."
            )
        } else {
            EmptyStateView(
                symbol: "cube.box",
                title: "Choose a model to start",
                message: "Install a local model, or connect a cloud provider in Providers.",
                actionTitle: "Open Models",
                action: { container.selectedDestination = .models }
            )
        }
    }

    // MARK: - Window Toolbar

    @ToolbarContentBuilder
    private var chatToolbar: some ToolbarContent {
        if viewModel.activeConversation.isTemporary {
            ToolbarItem(placement: .primaryAction) {
                StatusBadge("Temporary, not saved", tone: .warning, symbol: "eye.slash")
            }
        }
        if viewModel.activeConversation.parentConversationID != nil {
            ToolbarItem(placement: .primaryAction) {
                CapabilityBadge("Branch", symbol: "arrow.triangle.branch")
                    .help("This chat was branched from an earlier message")
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("New Chat") { viewModel.startNewConversation(temporary: false) }
                Button("New Temporary Chat") { viewModel.startNewConversation(temporary: true) }
                Divider()
                Button("Export as Markdown…") { exportConversation(asJSON: false) }
                Button("Export as JSON…") { exportConversation(asJSON: true) }
                if !viewModel.activeConversation.isTemporary {
                    Divider()
                    Button("Duplicate Chat") {
                        Task { await viewModel.duplicateConversation(viewModel.activeConversationSnapshot) }
                    }
                }
            } label: {
                Label("Chat actions", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("Chat actions")

            Button {
                viewModel.showInspector.toggle()
            } label: {
                Label(viewModel.showInspector ? "Hide inspector" : "Show inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(viewModel.showInspector ? "Hide inspector (⌥⌘I)" : "Show inspector (⌥⌘I)")
        }
    }

    // MARK: - Files

    private func pickImages() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg, .heic, .webP, .gif]
        if panel.runModal() == .OK {
            panel.urls.forEach(viewModel.attachImage(from:))
        }
    }

    private func pickPDF() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.pdf]
        if panel.runModal() == .OK, let url = panel.url { openPDF(url) }
    }

    private func openPDF(_ url: URL) {
        do {
            pendingPDF = PendingPDF(info: try container.documentService.inspectPDF(at: url))
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        for file in files {
            file.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    switch url.pathExtension.lowercased() {
                    case "pdf": openPDF(url)
                    case "png", "jpg", "jpeg", "heic", "webp", "gif": viewModel.attachImage(from: url)
                    default: viewModel.errorMessage = "Synora can add images and PDFs to a chat, but not \(url.lastPathComponent)."
                    }
                }
            }
        }
        return !files.isEmpty
    }

    private func exportConversation(asJSON: Bool) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let safeTitle = viewModel.activeConversation.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeTitle).\(asJSON ? "json" : "md")"
        panel.allowedContentTypes = asJSON ? [.json] : [.plainText]

        if panel.runModal() == .OK, let url = panel.url {
            do {
                if asJSON {
                    let data = try viewModel.exportActiveConversationJSON()
                    try data.write(to: url, options: .atomic)
                } else {
                    let md = viewModel.exportActiveConversationMarkdown()
                    try md.write(to: url, atomically: true, encoding: .utf8)
                }
                exportStatusText = "Saved conversation to \(url.lastPathComponent) (API keys are never exported)."
                showExportAlert = true
            } catch {
                viewModel.errorMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }
}
