import Foundation
import Observation

/// Pending local-to-cloud transfer authorization request presented to the user (ADR-0018).
public struct PendingCloudTransferRequest: Identifiable, Sendable {
    public let id = UUID()
    public let targetModel: ModelDescriptor
    public let explanation: String
    public let pendingSendText: String?
}

/// @MainActor @Observable ViewModel driving the native SwiftUI Chat workspace.
/// Communicates exclusively through `InferenceProvider`, `ConversationRepository`, `ContextManager`,
/// `InferenceSessionTracker`, `UsageAccountingService`, and `ModelRouter`.
@MainActor
@Observable
public final class ChatViewModel {
    private let conversationRepository: ConversationRepository
    private let providerRegistry: ProviderRegistry
    private let contextManager: ContextManager
    private let sessionTracker: InferenceSessionTracker
    private let usageService: UsageAccountingService
    private let modelRouter: ModelRouter
    private let preferences: PreferencesStore
    private let logStore: LogStore

    public var conversations: [Conversation] = []
    public var activeConversation: Conversation {
        didSet {
            if activeConversation.id != activeConversationID { activeConversationID = activeConversation.id }
        }
    }
    /// Changes only when another conversation opens, so views that need just the identity
    /// are not redrawn for every streamed token.
    public private(set) var activeConversationID: UUID
    /// The reply being written, or nil. Its text is not in `activeConversation` yet.
    public private(set) var streamingReply: StreamingReply?
    public var availableModels: [ModelDescriptor] = []
    public var searchQuery: String = ""
    public var composerText: String = ""
    public var pendingAttachments: [MessageAttachment] = []
    public var useLocalKnowledgeBase: Bool = false
    public var lastRetrievedHits: [KnowledgeSearchHit] = []
    public var modalityWarning: String?
    public var isGenerating: Bool = false
    public var isTranscribingDictation: Bool = false
    public var dictationStatusText: String?
    public var lastSpeechMetrics: SpeechRecognitionMetrics?
    public var lastVisionMetrics: VisionInferenceMetrics?
    public var modelLoadingStatus: String?
    public var errorMessage: String?
    public var knowledgeBaseService: LocalKnowledgeBaseService?
    public var ocrService: NativeOCRService?
    public var documentService: DocumentUnderstandingService?
    public var attachmentStore: AttachmentStore?
    public var audioCaptureService: NativeAudioCaptureService?
    public var speechSynthesisService: NativeSpeechSynthesisService?
    public var speechProviderResolver: (() -> any SpeechRecognitionProvider)?
    public var lastErrorMessage: String?
    public var isShuttingDown: Bool = false
    public var showInspector: Bool {
        didSet { preferences.showInferenceInspector = showInspector }
    }
    public var allowContextTrimming: Bool = true
    public var lastDroppedContextCount: Int = 0
    public var pendingCloudTransfer: PendingCloudTransferRequest?
    /// The cloud speech engine waiting for permission to receive dictation in this chat.
    public var pendingCloudDictation: ProviderID?

    public var favoriteModelKeys: Set<String>
    public var recentModelKeys: [String]
    public var defaultModelKey: String?

    public var onStateMutated: (() -> Void)?

    private var activeGenerationTask: Task<Void, Never>?
    /// Chosen when dictation starts, so changing the engine while talking cannot redirect the recording.
    private var dictation: (provider: any SpeechRecognitionProvider, options: SpeechRecognitionOptions)?
    private var dictationTask: Task<Void, Never>?
    private var dictationClip: RecordedAudioClip?
    /// The cloud speech engine allowed in each chat. Never saved.
    private var cloudDictationConsent: [UUID: ProviderID] = [:]
    private var activeRequestID: UUID?

    public init(
        conversationRepository: ConversationRepository,
        providerRegistry: ProviderRegistry,
        contextManager: ContextManager,
        sessionTracker: InferenceSessionTracker,
        usageService: UsageAccountingService,
        modelRouter: ModelRouter,
        preferences: PreferencesStore,
        logStore: LogStore
    ) {
        self.conversationRepository = conversationRepository
        self.providerRegistry = providerRegistry
        self.contextManager = contextManager
        self.sessionTracker = sessionTracker
        self.usageService = usageService
        self.modelRouter = modelRouter
        self.preferences = preferences
        self.logStore = logStore
        self.showInspector = preferences.showInferenceInspector
        self.favoriteModelKeys = Set(preferences.favoriteModelKeys)
        self.recentModelKeys = preferences.recentModelKeys
        self.defaultModelKey = preferences.defaultModelKey

        let initialModel = preferences.defaultModelKey.flatMap(ModelID.init(canonicalKey:))
        let initialConversation = Conversation(
            selectedProviderID: initialModel?.providerID ?? .ollama,
            selectedModelID: initialModel,
            privacyClassification: (initialModel?.providerID ?? .ollama) == .ollama ? .localOnly : .cloudOrigin
        )
        self.activeConversation = initialConversation
        self.activeConversationID = initialConversation.id
    }

    // MARK: - Derived State

    /// The active conversation including any text still being streamed. Use it to save, copy or export.
    public var activeConversationSnapshot: Conversation {
        guard let streamingReply else { return activeConversation }
        var snapshot = activeConversation
        Self.write(streamingReply, into: &snapshot)
        return snapshot
    }

    private static func write(_ reply: StreamingReply, into conversation: inout Conversation) {
        guard let index = conversation.messages.lastIndex(where: { $0.id == reply.messageID }) else { return }
        conversation.messages[index].content = reply.content
        conversation.messages[index].reasoningContent = reply.reasoning.isEmpty ? nil : reply.reasoning
    }

    public var selectedModelDescriptor: ModelDescriptor? {
        guard let modelID = activeConversation.selectedModelID else { return nil }
        return availableModels.first(where: { $0.id == modelID })
    }

    public var filteredConversations: [Conversation] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return conversations }
        return conversations.filter { convo in
            convo.title.lowercased().contains(q)
                || convo.messages.contains(where: { $0.content.lowercased().contains(q) })
        }
    }

    public var contextAssessment: ContextAssessment {
        let capacity = activeConversation.generationSettings.contextLength
            ?? selectedModelDescriptor?.contextCapacity
            ?? 4096
        return contextManager.assess(
            systemPrompt: activeConversation.generationSettings.systemPrompt,
            messages: activeConversation.messages,
            configuredContextLength: capacity
        )
    }

    public var lastAssistantMetrics: InferenceMetrics? {
        activeConversation.messages.last(where: { $0.role == .assistant })?.metrics
    }

    // MARK: - Catalog & Model Selection

    public func updateAvailableModels(_ models: [ModelDescriptor]) {
        self.availableModels = models
        if activeConversation.selectedModelID == nil {
            if let defKey = defaultModelKey,
               let defID = ModelID(canonicalKey: defKey),
               let found = models.first(where: { $0.id == defID }) {
                activeConversation.selectedModelID = found.id
                activeConversation.selectedProviderID = found.id.providerID
                activeConversation.selectedModelDigest = found.digest
            } else if let firstLocal = models.first(where: { $0.executionLocation == .local && $0.isAvailable }) {
                activeConversation.selectedModelID = firstLocal.id
                activeConversation.selectedProviderID = firstLocal.id.providerID
                activeConversation.selectedModelDigest = firstLocal.digest
            } else if let firstAny = models.first(where: { $0.isAvailable }) {
                activeConversation.selectedModelID = firstAny.id
                activeConversation.selectedProviderID = firstAny.id.providerID
                activeConversation.selectedModelDigest = firstAny.digest
            }
        }
    }

    public func requestModelSelection(_ model: ModelDescriptor) {
        errorMessage = nil
        let decision = modelRouter.evaluateDispatch(
            conversation: activeConversation,
            targetModel: model,
            localOnlyMode: preferences.localOnlyMode
        )

        switch decision {
        case .allowed:
            applyModelSelection(model, authorizeCloudTransfer: false)
        case .requiresLocalToCloudConsent(_, _, let explanation):
            pendingCloudTransfer = PendingCloudTransferRequest(
                targetModel: model,
                explanation: explanation,
                pendingSendText: nil
            )
        case .blocked(let reason):
            errorMessage = reason
        }
    }

    public func confirmPendingCloudTransfer() {
        guard let pending = pendingCloudTransfer else { return }
        pendingCloudTransfer = nil
        applyModelSelection(pending.targetModel, authorizeCloudTransfer: true)
        if let text = pending.pendingSendText {
            composerText = text
            sendCurrentComposer()
        }
    }

    public func cancelPendingCloudTransfer() {
        pendingCloudTransfer = nil
    }

    private func applyModelSelection(_ model: ModelDescriptor, authorizeCloudTransfer: Bool) {
        activeConversation.selectedProviderID = model.id.providerID
        activeConversation.selectedModelID = model.id
        activeConversation.selectedModelDigest = model.digest
        if model.executionLocation == .cloud {
            if authorizeCloudTransfer {
                activeConversation.privacyClassification = .cloudAuthorized
            } else if activeConversation.messages.isEmpty {
                activeConversation.privacyClassification = .cloudOrigin
            }
        }
        preferences.recordRecentModel(model.id)
        recentModelKeys = preferences.recentModelKeys
        Task { await persistActiveConversationIfNeeded() }
    }

    public func toggleFavorite(_ modelID: ModelID) {
        favoriteModelKeys = Set(preferences.toggleFavorite(modelID))
    }

    public func setDefaultModel(_ modelID: ModelID) {
        preferences.defaultModelKey = modelID.canonicalKey
        defaultModelKey = modelID.canonicalKey
    }

    // MARK: - Multimodal Image, Clipboard, OCR, PDF & Voice Dictation

    public func attachImage(from url: URL) {
        errorMessage = nil
        do {
            let isCloud = selectedModelDescriptor?.executionLocation == .cloud
            let processed = try ImageProcessingService.processImageURL(
                url,
                options: preferences.imageProcessingOptions,
                forCloudTransfer: isCloud
            )
            appendProcessedImage(processed)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func pasteImageFromClipboard() {
        errorMessage = nil
        do {
            let isCloud = selectedModelDescriptor?.executionLocation == .cloud
            if let processed = try ImageProcessingService.extractClipboardImage(
                options: preferences.imageProcessingOptions,
                forCloudTransfer: isCloud
            ) {
                appendProcessedImage(processed)
            } else {
                errorMessage = "No image found in the macOS clipboard."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func appendProcessedImage(_ processed: ProcessedImageResult) {
        pendingAttachments.append(processed.attachment)
        lastVisionMetrics = VisionInferenceMetrics(
            imageCount: pendingAttachments.count,
            originalDimensions: pendingAttachments.compactMap(\.originalDimensions),
            processedDimensions: pendingAttachments.compactMap(\.processedDimensions),
            preprocessingDurationSeconds: processed.preprocessingDurationSeconds,
            metadataStripped: processed.attachment.metadataStripped,
            provenance: .measured
        )
        evaluateModalityCompatibility()
    }

    public func removeAttachment(id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
        if pendingAttachments.isEmpty { lastVisionMetrics = nil }
        evaluateModalityCompatibility()
    }

    /// Runs local Apple Vision OCR on an attached image and inserts extracted text into the composer
    /// without requiring a vision-language model (ADR-0035).
    public func runOCROnAttachment(_ attachment: MessageAttachment, removeImageAfter: Bool = false) async {
        guard let ocr = ocrService, let data = Data(base64Encoded: attachment.base64Data) else { return }
        errorMessage = nil
        do {
            let result = try await ocr.recognizeText(in: data)
            let extracted = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !extracted.isEmpty else {
                errorMessage = "Native OCR did not detect readable text in \(attachment.fileName)."
                return
            }
            let prefix = composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
            composerText += "\(prefix)[OCR from \(attachment.fileName)]\n\(extracted)"
            if removeImageAfter {
                removeAttachment(id: attachment.id)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importPDFDocument(url: URL, pages: [Int], mode: PDFExtractionMode) async {
        guard let docService = documentService else { return }
        errorMessage = nil
        do {
            let extracted = try await docService.extract(
                from: url,
                pages: pages,
                mode: mode,
                imageOptions: preferences.imageProcessingOptions
            )
            if !extracted.renderedImages.isEmpty {
                pendingAttachments.append(contentsOf: extracted.renderedImages)
                evaluateModalityCompatibility()
            } else {
                let prefix = composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
                composerText += "\(prefix)[Document: \(extracted.contentPart.fileName) (\(extracted.contentPart.extractionMode))]\n\(extracted.contentPart.extractedText)"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Toggles composer voice dictation: Record -> Transcribe -> Append to draft (never auto-sends unless enabled).
    /// Asks first when the speech engine would send the recording to the cloud (ADR-0037).
    public func toggleVoiceDictation() async {
        guard let capture = audioCaptureService else { return }
        errorMessage = nil

        if capture.state.isRecording {
            guard dictation != nil else {
                errorMessage = "Voice is using the microphone. Finish or cancel that recording first."
                return
            }
            finishDictation()
            await dictationTask?.value
            return
        }

        guard let provider = speechProviderResolver?() else { return }
        if provider.executionLocation == .cloud {
            guard !preferences.localOnlyMode else {
                errorMessage = SpeechRecognitionError.cloudBlockedByLocalOnlyMode.localizedDescription
                return
            }
            guard cloudDictationConsent[activeConversationID] == provider.providerID else {
                pendingCloudDictation = provider.providerID
                return
            }
        }

        dictation = (provider, SpeechRecognitionOptions(
            modelID: preferences.selectedSpeechModelID,
            languageCode: preferences.selectedSpeechLanguage
        ))
        do {
            try await capture.startRecording { [weak self] in self?.finishDictation(atTimeLimit: true) }
        } catch {
            dictation = nil
            errorMessage = error.localizedDescription
        }
    }

    /// Applies to this chat and this speech engine until Synora quits.
    public func confirmCloudDictation(_ providerID: ProviderID) async {
        cloudDictationConsent[activeConversationID] = providerID
        pendingCloudDictation = nil
        await toggleVoiceDictation()
    }

    public func cancelVoiceDictation() {
        audioCaptureService?.cancelRecording()
        dictation = nil
        dictationTask?.cancel()
        dictationTask = nil
        // Quitting does not wait for the speech engine, so the file is deleted here.
        dictationClip.map(NativeAudioCaptureService.discardTemporaryClip)
        dictationClip = nil
        isTranscribingDictation = false
        dictationStatusText = nil
    }

    /// Closes the microphone before it returns.
    func finishDictation(atTimeLimit: Bool = false) {
        guard let capture = audioCaptureService, let (provider, options) = dictation else { return }
        dictation = nil
        do {
            let clip = try capture.stopRecording()
            dictationClip = clip
            isTranscribingDictation = true
            dictationStatusText = "Transcribing with \(provider.displayName)…"
            dictationTask = Task { await transcribeDictationClip(clip, provider: provider, options: options, atTimeLimit: atTimeLimit) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func transcribeDictationClip(
        _ clip: RecordedAudioClip,
        provider: any SpeechRecognitionProvider,
        options: SpeechRecognitionOptions,
        atTimeLimit: Bool
    ) async {
        defer { NativeAudioCaptureService.discardTemporaryClip(clip) }
        var failure: Error?
        do {
            // Local-Only Mode can be turned on while recording.
            if preferences.localOnlyMode && provider.executionLocation == .cloud {
                throw SpeechRecognitionError.cloudBlockedByLocalOnlyMode
            }
            let result = try await provider.transcribe(audioURL: clip.fileURL, options: options) { [weak self] _, partial in
                if let partial {
                    Task { @MainActor in
                        guard let self, self.isTranscribingDictation else { return }
                        self.dictationStatusText = partial
                    }
                }
            }
            guard !Task.isCancelled else { return }
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            lastSpeechMetrics = result.metrics
            if !text.isEmpty {
                if composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    composerText = text
                } else {
                    composerText += " \(text)"
                }
                if preferences.autoSendDictation {
                    sendCurrentComposer()
                }
            }
        } catch {
            failure = error
        }

        guard !Task.isCancelled else { return }
        if let failure {
            errorMessage = failure.localizedDescription
        } else if atTimeLimit, let capture = audioCaptureService {
            let limit = AudioCaptureError.bufferLimitExceeded(maxSeconds: capture.maxRecordingDurationSeconds)
            errorMessage = "\(limit.localizedDescription) What you said up to then was kept."
        }
        dictationClip = nil
        dictationTask = nil
        isTranscribingDictation = false
        dictationStatusText = nil
    }

    public func readAloudMessage(_ message: ChatMessage) async {
        guard let tts = speechSynthesisService else { return }
        if case .speaking(let activeID, _) = tts.playbackState, activeID == message.id {
            await tts.stop()
            return
        }
        _ = try? await tts.speak(
            text: message.content,
            messageID: message.id,
            options: preferences.speechSynthesisOptions
        )
    }

    public func evaluateModalityCompatibility() {
        guard !pendingAttachments.isEmpty else {
            modalityWarning = nil
            return
        }
        if let model = selectedModelDescriptor, !model.capabilities.inputModalities.contains(.vision) {
            modalityWarning = "\(model.displayName) does not declare vision/image input support. Switch to a vision model (e.g. qwen3-vl, gemma3, gpt-4o, claude, gemini) or click OCR to extract text locally."
        } else {
            modalityWarning = nil
        }
    }

    // MARK: - Conversation Lifecycle

    public func loadConversations() async {
        do {
            conversations = try await conversationRepository.listConversations()
            if activeConversation.messages.isEmpty, let first = conversations.first, !activeConversation.isTemporary {
                activeConversation = first
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func startNewConversation(temporary: Bool = false) {
        stopGeneration()
        let selected = selectedModelDescriptor
        let privacy: PrivacyClassification = (selected?.executionLocation == .cloud) ? .cloudOrigin : .localOnly
        activeConversation = Conversation(
            title: temporary ? "Temporary Chat" : "New Chat",
            selectedProviderID: selected?.id.providerID ?? .ollama,
            selectedModelID: selected?.id ?? activeConversation.selectedModelID,
            selectedModelDigest: selected?.digest,
            generationSettings: activeConversation.generationSettings,
            privacyClassification: privacy,
            isTemporary: temporary
        )
        errorMessage = nil
        lastDroppedContextCount = 0
    }

    public func selectConversation(_ conversation: Conversation) {
        stopGeneration()
        activeConversation = conversation
        errorMessage = nil
    }

    public func renameConversation(_ conversation: Conversation, to newTitle: String) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = conversation
        updated.title = trimmed
        updated.updatedAt = Date()
        if activeConversation.id == updated.id {
            activeConversation.title = trimmed
        }
        if !updated.isTemporary {
            try? await conversationRepository.saveConversation(updated)
            await loadConversations()
        }
    }

    public func duplicateConversation(_ conversation: Conversation) async {
        guard !conversation.isTemporary else { return }
        do {
            let copy = try await conversationRepository.duplicateConversation(conversation)
            await loadConversations()
            activeConversation = copy
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteConversation(_ conversation: Conversation) async {
        if activeConversation.id == conversation.id {
            startNewConversation(temporary: false)
        }
        if !conversation.isTemporary {
            try? await conversationRepository.deleteConversation(id: conversation.id)
            await loadConversations()
        }
    }

    public func clearAllHistory() async {
        stopGeneration()
        try? await conversationRepository.deleteAllConversations()
        conversations = []
        startNewConversation(temporary: false)
    }

    public func applyPreset(_ preset: GenerationPreset) {
        let sys = activeConversation.generationSettings.systemPrompt
        activeConversation.generationSettings = preset.settings
        activeConversation.generationSettings.systemPrompt = sys
        Task { await persistActiveConversationIfNeeded() }
    }

    public func exportActiveConversationMarkdown() -> String {
        conversationRepository.exportMarkdown(for: activeConversationSnapshot)
    }

    public func exportActiveConversationJSON() throws -> Data {
        try conversationRepository.exportJSON(for: activeConversationSnapshot)
    }

    // MARK: - Edit / Branch / Truncate / Regenerate

    public func editMessageByBranching(messageID: UUID, newContent: String) async {
        stopGeneration()
        do {
            let branch = try await conversationRepository.branchConversation(
                from: activeConversation,
                atMessageID: messageID,
                editedContent: newContent
            )
            activeConversation = branch
            if !branch.isTemporary {
                await loadConversations()
            }
            if branch.messages.last?.role == .user {
                await runInferenceForActiveConversation()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func editMessageByTruncating(messageID: UUID, newContent: String) async {
        stopGeneration()
        if activeConversation.isTemporary {
            guard let idx = activeConversation.messages.firstIndex(where: { $0.id == messageID }) else { return }
            activeConversation.messages[idx].content = newContent
            activeConversation.messages = Array(activeConversation.messages[...idx])
            if activeConversation.messages.last?.role == .user {
                await runInferenceForActiveConversation()
            }
            return
        }

        do {
            if let truncated = try await conversationRepository.truncateMessages(
                in: activeConversation.id,
                afterMessageID: messageID,
                updatedContent: newContent
            ) {
                activeConversation = truncated
                await loadConversations()
                if activeConversation.messages.last?.role == .user {
                    await runInferenceForActiveConversation()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func regenerateLastResponse() {
        guard !isGenerating else { return }
        if activeConversation.messages.last?.role == .assistant {
            activeConversation.messages.removeLast()
        }
        guard activeConversation.messages.last?.role == .user else { return }
        Task {
            await persistActiveConversationIfNeeded()
            await runInferenceForActiveConversation()
        }
    }

    // MARK: - Sending & Streaming Inference

    public func sendCurrentComposer() {
        guard !isShuttingDown else {
            errorMessage = LifecycleRejectionError.shuttingDown(operation: "inference").localizedDescription
            return
        }
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (!text.isEmpty || !pendingAttachments.isEmpty), !isGenerating else { return }
        errorMessage = nil

        guard let model = selectedModelDescriptor else {
            errorMessage = "Select an installed local model or configured cloud model before sending."
            return
        }

        let decision = modelRouter.evaluateDispatch(
            conversation: activeConversation,
            targetModel: model,
            localOnlyMode: preferences.localOnlyMode
        )
        switch decision {
        case .blocked(let reason):
            errorMessage = reason
            return
        case .requiresLocalToCloudConsent(_, _, let explanation):
            pendingCloudTransfer = PendingCloudTransferRequest(
                targetModel: model,
                explanation: explanation,
                pendingSendText: text
            )
            return
        case .allowed:
            break
        }

        if !pendingAttachments.isEmpty, !model.capabilities.inputModalities.contains(.vision) {
            errorMessage = "\(model.displayName) does not support image inputs. Select a vision-capable model or extract text with Native OCR instead."
            return
        }

        let attached = pendingAttachments
        let visionMeta = lastVisionMetrics
        composerText = ""
        pendingAttachments = []
        modalityWarning = nil

        if activeConversation.messages.isEmpty && (activeConversation.title == "New Chat" || activeConversation.title == "Temporary Chat") {
            let cleanTitle = text.isEmpty ? (attached.first?.fileName ?? "Image Chat") : text.replacingOccurrences(of: "\n", with: " ")
            activeConversation.title = String(cleanTitle.prefix(48)) + (cleanTitle.count > 48 ? "…" : "")
        }

        var parts: [MessageContentPart] = []
        if !text.isEmpty { parts.append(.text(text)) }
        for att in attached {
            parts.append(.image(StoredAttachmentReference(
                id: att.id,
                fileName: att.fileName,
                mimeType: att.mimeType,
                byteCount: att.byteCount,
                representation: .processed,
                originalDimensions: att.originalDimensions,
                processedDimensions: att.processedDimensions,
                metadataStripped: att.metadataStripped,
                wasResized: att.wasResized
            )))
        }

        let userMessage = ChatMessage(
            conversationID: activeConversation.id,
            role: .user,
            content: text,
            attachments: attached,
            contentParts: parts,
            completionStatus: .completed
        )
        activeConversation.messages.append(userMessage)
        activeConversation.updatedAt = Date()

        Task {
            await persistAttachmentsExternally(for: userMessage)
            await persistActiveConversationIfNeeded()
            await runInferenceForActiveConversation(visionMetrics: visionMeta)
        }
    }

    /// Sends current composer text (used by Voice Mode) and awaits the final assistant response string.
    public func sendAndAwaitResponse(transcriptionPart: TranscriptionContentPart? = nil) async -> String? {
        guard !isShuttingDown else {
            errorMessage = LifecycleRejectionError.shuttingDown(operation: "voice inference").localizedDescription
            return nil
        }
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating, let model = selectedModelDescriptor else { return nil }

        let decision = modelRouter.evaluateDispatch(
            conversation: activeConversation,
            targetModel: model,
            localOnlyMode: preferences.localOnlyMode
        )
        guard case .allowed = decision else {
            if case .blocked(let reason) = decision { errorMessage = reason }
            if case .requiresLocalToCloudConsent(_, _, let exp) = decision { errorMessage = exp }
            return nil
        }

        composerText = ""
        var parts: [MessageContentPart] = [.text(text)]
        if let tp = transcriptionPart { parts.append(.transcription(tp)) }

        let userMsg = ChatMessage(
            conversationID: activeConversation.id,
            role: .user,
            content: text,
            contentParts: parts,
            completionStatus: .completed
        )
        activeConversation.messages.append(userMsg)
        activeConversation.updatedAt = Date()
        await persistActiveConversationIfNeeded()
        await runInferenceForActiveConversation(visionMetrics: nil)
        await activeGenerationTask?.value
        return activeConversation.messages.last(where: { $0.role == .assistant })?.content
    }

    private func persistAttachmentsExternally(for message: ChatMessage) async {
        guard !activeConversation.isTemporary, let store = attachmentStore else { return }
        for att in message.attachments {
            if let raw = Data(base64Encoded: att.base64Data) {
                let ref = StoredAttachmentReference(
                    id: att.id,
                    fileName: att.fileName,
                    mimeType: att.mimeType,
                    byteCount: att.byteCount,
                    representation: .processed,
                    originalDimensions: att.originalDimensions,
                    processedDimensions: att.processedDimensions,
                    metadataStripped: att.metadataStripped,
                    wasResized: att.wasResized
                )
                _ = try? await store.store(data: raw, reference: ref)
                try? await store.link(attachmentID: att.id, toMessageID: message.id)
            }
        }
    }

    public func stopGeneration() {
        if let reqID = activeRequestID {
            Task { await sessionTracker.cancelSession(requestID: reqID) }
        }
        activeGenerationTask?.cancel()
        activeGenerationTask = nil
        // Keep what was written so far. The cancelled task adds any last buffered text.
        if let streamingReply { Self.write(streamingReply, into: &activeConversation) }
        streamingReply = nil
        isGenerating = false
        modelLoadingStatus = nil
    }

    /// Stage 2 & Stage 3 shutdown helper: cancels any active generation, ensures any in-progress
    /// partial assistant response is marked `.cancelled` (never `.completed`), and flushes to SQLite.
    public func cancelAndFlushForShutdown() async {
        if let reqID = activeRequestID {
            await sessionTracker.cancelSession(requestID: reqID)
        }
        let runningTask = activeGenerationTask
        runningTask?.cancel()
        if let runningTask {
            // Wait briefly for the cancelled task's cleanup & persistence block to finish cleanly
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await runningTask.value }
                group.addTask { try? await Task.sleep(for: .milliseconds(600)) }
                _ = await group.next()
                group.cancelAll()
            }
        }
        activeGenerationTask = nil
        activeRequestID = nil
        if let streamingReply { Self.write(streamingReply, into: &activeConversation) }
        streamingReply = nil
        isGenerating = false
        modelLoadingStatus = nil

        // Guarantee no streaming message is persisted as `.streaming` or falsely `.completed`
        var mutated = false
        for i in activeConversation.messages.indices {
            if activeConversation.messages[i].completionStatus == .streaming {
                activeConversation.messages[i].completionStatus = .cancelled
                mutated = true
            }
        }
        if mutated || !activeConversation.messages.isEmpty {
            activeConversation.updatedAt = Date()
            await persistActiveConversationIfNeeded()
        }
    }

    private func runInferenceForActiveConversation(visionMetrics: VisionInferenceMetrics? = nil) async {
        guard let model = selectedModelDescriptor else {
            errorMessage = "No model selected."
            return
        }

        guard let provider = await providerRegistry.provider(for: model.id.providerID) else {
            errorMessage = InferenceError.providerNotConfigured(providerName: model.providerName).localizedDescription
            return
        }

        // Re-check local-only mode unconditionally before dispatch
        if preferences.localOnlyMode && provider.executionLocation == .cloud {
            errorMessage = InferenceError.localOnlyModeBlocked(providerName: provider.displayName).localizedDescription
            return
        }

        let requestID = UUID()
        activeRequestID = requestID
        isGenerating = true
        errorMessage = nil
        modelLoadingStatus = nil

        let assistantID = UUID()
        let placeholder = ChatMessage(
            id: assistantID,
            conversationID: activeConversation.id,
            role: .assistant,
            content: "",
            reasoningContent: nil,
            providerID: model.id.providerID,
            modelID: model.id,
            modelDigest: model.digest,
            completionStatus: .streaming
        )
        activeConversation.messages.append(placeholder)
        let reply = StreamingReply(messageID: assistantID)
        streamingReply = reply

        let ctxCapacity = activeConversation.generationSettings.contextLength ?? model.contextCapacity ?? 4096
        let historyWithoutPlaceholder = Array(activeConversation.messages.dropLast())

        // Optional Local RAG retrieval (Phase 5)
        var effectiveSettings = activeConversation.generationSettings
        if useLocalKnowledgeBase,
           let kb = knowledgeBaseService,
           let latestUserPrompt = historyWithoutPlaceholder.last(where: { $0.role == .user })?.content,
           !latestUserPrompt.isEmpty {
            let embedModel = preferences.kbEmbeddingModel.isEmpty ? nil : preferences.kbEmbeddingModel
            let hits = (try? await kb.search(query: latestUserPrompt, topK: 3, embeddingModel: embedModel)) ?? []
            lastRetrievedHits = hits
            if !hits.isEmpty {
                let contextBlock = LocalKnowledgeBaseService.formatContextBlock(hits: hits)
                effectiveSettings.systemPrompt = effectiveSettings.systemPrompt.isEmpty
                    ? contextBlock
                    : "\(effectiveSettings.systemPrompt)\n\n\(contextBlock)"
            }
        } else {
            lastRetrievedHits = []
        }

        let builtContext = contextManager.buildTransmittedMessages(
            systemPrompt: effectiveSettings.systemPrompt,
            messages: historyWithoutPlaceholder,
            configuredContextLength: ctxCapacity,
            allowTrimming: allowContextTrimming
        )
        lastDroppedContextCount = builtContext.droppedCount

        let request = InferenceRequest(
            requestID: requestID,
            conversationID: activeConversation.isTemporary ? nil : activeConversation.id,
            modelID: model.id,
            messages: builtContext.messages,
            settings: effectiveSettings
        )

        let task = Task { [weak self] in
            guard let self else { return }
            let startDate = Date()

            await self.sessionTracker.beginSession(
                requestID: requestID,
                conversationID: self.activeConversation.isTemporary ? nil : self.activeConversation.id,
                providerID: provider.providerID,
                providerName: provider.displayName,
                modelID: model.id,
                executionLocation: provider.executionLocation
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.activeGenerationTask?.cancel()
                }
            }
            self.onStateMutated?()

            var pendingContent = ""
            var pendingReasoning = ""
            var lastFlush = ContinuousClock.now
            var finalMetrics: InferenceMetrics?
            var finalStatus: MessageCompletionStatus = .completed
            var capturedError: String?

            @MainActor func flushBuffers(force: Bool = false) {
                let elapsed = lastFlush.duration(to: .now)
                guard force || elapsed >= .milliseconds(30) else { return }
                guard !pendingContent.isEmpty || !pendingReasoning.isEmpty else { return }
                reply.append(content: pendingContent, reasoning: pendingReasoning)
                pendingContent.removeAll(keepingCapacity: true)
                pendingReasoning.removeAll(keepingCapacity: true)
                lastFlush = .now
            }

            do {
                let stream = provider.stream(request: request)
                for try await event in stream {
                    switch event {
                    case .started:
                        break
                    case .modelLoading(let status):
                        self.modelLoadingStatus = status
                    case .textDelta(let delta):
                        self.modelLoadingStatus = nil
                        pendingContent.append(delta)
                        flushBuffers()
                    case .reasoningDelta(let delta):
                        self.modelLoadingStatus = nil
                        pendingReasoning.append(delta)
                        flushBuffers()
                    case .toolCallDelta:
                        break
                    case .usage:
                        break
                    case .completed(var metrics):
                        flushBuffers(force: true)
                        if let estimated = await self.usageService.estimateCost(
                            for: model,
                            modelName: model.id.modelName,
                            executionLocation: provider.executionLocation,
                            usage: metrics.usage
                        ) {
                            metrics.estimatedCostUSD = estimated
                        }
                        if let visionMetrics {
                            metrics.visionMetrics = visionMetrics
                        }
                        finalMetrics = metrics
                    case .cancelled:
                        flushBuffers(force: true)
                        finalStatus = .cancelled
                    }
                }
                if Task.isCancelled {
                    finalStatus = .cancelled
                }
            } catch let err as InferenceError where err == .cancelled {
                flushBuffers(force: true)
                finalStatus = .cancelled
            } catch is CancellationError {
                flushBuffers(force: true)
                finalStatus = .cancelled
            } catch {
                flushBuffers(force: true)
                finalStatus = .failed
                capturedError = error.localizedDescription
                self.errorMessage = error.localizedDescription
            }

            flushBuffers(force: true)
            // One assignment, so the finished message appears in a single update.
            var finished = self.activeConversation
            Self.write(reply, into: &finished)
            if let idx = finished.messages.lastIndex(where: { $0.id == assistantID }) {
                finished.messages[idx].completionStatus = finalStatus
                finished.messages[idx].metrics = finalMetrics
                finished.messages[idx].errorMessage = capturedError
            }
            finished.updatedAt = Date()
            self.activeConversation = finished
            if self.streamingReply === reply { self.streamingReply = nil }
            self.isGenerating = false
            self.modelLoadingStatus = nil
            self.activeRequestID = nil
            self.activeGenerationTask = nil

            let sessionStatus: InferenceSessionStatus = switch finalStatus {
            case .completed: .completed
            case .cancelled: .cancelled
            case .failed: .failed
            case .streaming: .completed
            }

            await self.sessionTracker.finishSession(
                requestID: requestID,
                status: sessionStatus,
                metrics: finalMetrics,
                errorSummary: capturedError
            )

            // Record usage accounting when tokens or cloud request completed
            if let usage = finalMetrics?.usage {
                let record = UsageRecord(
                    requestID: requestID,
                    conversationID: self.activeConversation.isTemporary ? nil : self.activeConversation.id,
                    providerID: provider.providerID,
                    providerName: provider.displayName,
                    modelID: model.id,
                    executionLocation: provider.executionLocation,
                    inputTokens: usage.inputTokens ?? 0,
                    outputTokens: usage.outputTokens ?? 0,
                    cachedTokens: usage.cachedTokens ?? 0,
                    reasoningTokens: usage.reasoningTokens ?? 0,
                    durationSeconds: finalMetrics?.totalDurationSeconds ?? Date().timeIntervalSince(startDate),
                    estimatedCostUSD: finalMetrics?.estimatedCostUSD,
                    status: finalStatus
                )
                try? await self.usageService.record(record)
            }

            await self.persistActiveConversationIfNeeded()
            self.onStateMutated?()
        }

        activeGenerationTask = task
    }

    private func persistActiveConversationIfNeeded() async {
        guard !activeConversation.isTemporary else { return }
        do {
            try await conversationRepository.saveConversation(activeConversationSnapshot)
            conversations = try await conversationRepository.listConversations()
        } catch {
            await logStore.log(.error, category: .persistence, "Failed to save conversation: \(error.localizedDescription)")
        }
    }
}
