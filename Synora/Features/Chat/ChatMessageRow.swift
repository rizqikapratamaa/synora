import AppKit
import SwiftUI

/// One message. Equatable, so a change elsewhere in the chat does not redraw it.
struct ChatMessageRow: View, Equatable {
    let message: ChatMessage
    /// Set only while this message is being written.
    let reply: StreamingReply?
    let isLast: Bool
    let canChange: Bool
    let container: AppContainer
    let viewModel: ChatViewModel
    let onEdit: (ChatMessage) -> Void

    @State private var isHovered = false
    @FocusState private var hasFocusedAction: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.reply === rhs.reply && lhs.isLast == rhs.isLast && lhs.canChange == rhs.canChange
    }

    var body: some View {
        Group {
            if message.role == .user { userMessage } else { assistantMessage }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.role == .user ? "You" : "Reply from \(message.modelID?.modelName ?? "assistant")")
    }

    private var actionsAreVisible: Bool { isHovered || hasFocusedAction }

    // MARK: You

    private var userMessage: some View {
        VStack(alignment: .trailing, spacing: SynoraTokens.Spacing.xxs) {
            if !message.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        ForEach(message.attachments) { AttachmentThumbnail(attachment: $0) }
                    }
                }
                .fixedSize(horizontal: message.attachments.count < 3, vertical: true)
            }
            if !message.content.isEmpty {
                Text(message.content)
                    .font(SynoraTokens.Typography.reading)
                    .lineSpacing(SynoraTokens.Spacing.xxxs)
                    .textSelection(.enabled)
                    .padding(.horizontal, SynoraTokens.Spacing.lg)
                    .padding(.vertical, SynoraTokens.Spacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.bubble, style: .continuous)
                            .fill(SynoraTokens.Colors.selectionFill)
                    )
                    .frame(maxWidth: SynoraTokens.Size.bubbleMaxWidth, alignment: .trailing)
            }
            HStack(spacing: SynoraTokens.Spacing.xxxs) {
                SynoraCopyButton { message.content }
                if canChange {
                    SynoraIconButton(systemImage: "pencil", label: "Edit message", isCompact: true) { onEdit(message) }
                }
            }
            .foregroundStyle(.secondary)
            .focused($hasFocusedAction)
            .opacity(actionsAreVisible ? 1 : 0)
            .synoraAnimation(.quick, value: actionsAreVisible)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
            header
            ChatMessageBody(message: message, reply: reply, loadingStatus: { viewModel.modelLoadingStatus })
            if let error = message.errorMessage, !error.isEmpty {
                SynoraNotice(error, symbol: "exclamationmark.triangle.fill", tone: .critical)
            }
            if message.completionStatus != .streaming {
                footer
                    .synoraTransition(.fade)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            if let providerID = message.providerID {
                let location = ChatLocation(providerID: providerID, models: viewModel.availableModels)
                Image(systemName: LocationLabel.symbol(isLocal: location.isLocal))
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                    .foregroundStyle(LocationLabel.color(isLocal: location.isLocal))
                    .accessibilityHidden(true)
                Text(message.modelID?.modelName ?? "Assistant")
                    .font(SynoraTokens.Typography.caption.weight(.semibold))
                Text(location.isLocal ? "on this Mac" : "from \(location.name)")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(message.modelID?.modelName ?? "Assistant")
                    .font(SynoraTokens.Typography.caption.weight(.semibold))
            }
            switch message.completionStatus {
            case .cancelled: StatusBadge("Stopped", tone: .warning)
            case .failed: StatusBadge("Failed", tone: .critical)
            case .completed, .streaming: EmptyView()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: SynoraTokens.Spacing.xxxs) {
            HStack(spacing: SynoraTokens.Spacing.xxxs) {
                SynoraCopyButton(label: "Copy reply") { message.content }
                if !message.content.isEmpty {
                    ReadAloudButton(message: message, container: container)
                }
                if isLast && canChange {
                    SynoraIconButton(systemImage: "arrow.clockwise", label: "Regenerate reply", isCompact: true) {
                        viewModel.regenerateLastResponse()
                    }
                }
            }
            .focused($hasFocusedAction)
            if let summary = metricsSummary {
                Text(summary)
                    .font(SynoraTokens.Typography.caption.monospacedDigit())
                    .padding(.leading, SynoraTokens.Spacing.xs)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.leading, -SynoraTokens.Spacing.xs)
        .opacity(isLast || actionsAreVisible ? 1 : 0)
        .synoraAnimation(.quick, value: actionsAreVisible)
    }

    private var metricsSummary: String? {
        guard let metrics = message.metrics else { return nil }
        let parts = [
            metrics.tokensPerSecond.map(SynoraFormatter.tokensPerSecond),
            metrics.timeToFirstTokenSeconds.map { "\(SynoraFormatter.duration($0)) to first token" },
            metrics.usage?.outputTokens.map { "\($0) tokens" },
            metrics.estimatedCostUSD.map { "about \(SynoraFormatter.usd($0))" }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// The only view that reads streamed text, so it is the only one redrawn for each update.
private struct ChatMessageBody: View {
    let message: ChatMessage
    let reply: StreamingReply?
    let loadingStatus: () -> String?

    var body: some View {
        let content = reply?.content ?? message.content
        let reasoning = reply?.reasoning ?? message.reasoningContent ?? ""
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            if !reasoning.isEmpty {
                ReasoningDisclosureView(reasoning: reasoning, isStreaming: reply != nil && content.isEmpty)
            }
            if !content.isEmpty {
                MarkdownMessageView(content: content)
            }
            if reply != nil {
                StreamingIndicator(status(content: content, reasoning: reasoning), isAnimated: content.isEmpty)
            }
        }
    }

    private func status(content: String, reasoning: String) -> String {
        if !content.isEmpty { return "Writing" }
        if !reasoning.isEmpty { return "Thinking" }
        return loadingStatus() ?? "Waiting for \(message.modelID?.modelName ?? "the model")"
    }
}

/// Separate because playback progress changes many times per second.
private struct ReadAloudButton: View {
    let message: ChatMessage
    let container: AppContainer

    var body: some View {
        let isSpeaking = if case .speaking(let id, _) = container.speechSynthesisService.playbackState { id == message.id } else { false }
        SynoraIconButton(systemImage: isSpeaking ? "stop.circle" : "speaker.wave.2", label: isSpeaking ? "Stop reading aloud" : "Read aloud", isCompact: true) {
            Task { await container.chatViewModel.readAloudMessage(message) }
        }
        .foregroundStyle(isSpeaking ? SynoraTokens.Colors.accent : Color.secondary)
    }
}

struct AttachmentThumbnail: View {
    let attachment: MessageAttachment

    var body: some View {
        if let data = Data(base64Encoded: attachment.base64Data), let image = NSImage(data: data) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: SynoraTokens.Size.thumbnailWidth, maxHeight: SynoraTokens.Size.thumbnailHeight)
                    .clipShape(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous))
                Text(attachment.fileName)
                    .font(SynoraTokens.Typography.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Image \(attachment.fileName)")
        } else {
            CapabilityBadge(attachment.fileName, symbol: "photo")
        }
    }
}

/// Where a past reply came from. The model may be gone from the catalog, so fall back to the
/// provider's identity, and never call an unknown provider local.
struct ChatLocation: Equatable {
    let isLocal: Bool
    let name: String

    init(providerID: ProviderID, models: [ModelDescriptor]) {
        let local: [ProviderID: String] = [.ollama: "Ollama", .llamaCpp: "llama.cpp", .mlx: "MLX"]
        let cloud: [ProviderID: String] = [.openAI: "OpenAI", .anthropic: "Anthropic", .gemini: "Google Gemini", .openRouter: "OpenRouter"]
        if let localName = local[providerID] {
            self.init(isLocal: true, name: localName)
        } else {
            let known = models.first { $0.id.providerID == providerID }
            self.init(isLocal: known?.executionLocation == .local, name: cloud[providerID] ?? known?.providerName ?? providerID.rawValue)
        }
    }

    private init(isLocal: Bool, name: String) {
        self.isLocal = isLocal
        self.name = name
    }
}
