import Foundation
import Observation

/// Observable state for one side of a side-by-side model comparison.
public struct ComparisonSideState: Sendable {
    public var selectedModelID: ModelID?
    /// The model that wrote `content`. The selection can change afterwards.
    public fileprivate(set) var resultModelID: ModelID?
    /// Identifies one run, so a stopped run that ends late cannot touch the next one.
    fileprivate var runID: UUID?
    public var content: String = ""
    public var reasoning: String = ""
    public var isGenerating: Bool = false
    public var status: MessageCompletionStatus = .completed
    public var errorMessage: String?
    public var metrics: InferenceMetrics?

    public init(selectedModelID: ModelID? = nil) {
        self.selectedModelID = selectedModelID
    }
}

/// Drives concurrent side-by-side comparison of two models through `InferenceProvider` (ADR-0024).
@MainActor
@Observable
public final class CompareViewModel {
    private let providerRegistry: ProviderRegistry
    private let sessionTracker: InferenceSessionTracker
    private let usageService: UsageAccountingService
    private let preferences: PreferencesStore

    public var promptText: String = ""
    public var systemPrompt: String = ""
    public var temperature: Double = 0.7
    public var availableModels: [ModelDescriptor] = []

    public var left = ComparisonSideState()
    public var right = ComparisonSideState()

    public var errorBanner: String?
    public var isShuttingDown: Bool = false
    public var requiresCloudConfirmation: Bool = false
    public var pendingCloudTargetsSummary: String = ""

    private var leftTask: Task<Void, Never>?
    private var rightTask: Task<Void, Never>?
    public var onStateMutated: (() -> Void)?

    public init(
        providerRegistry: ProviderRegistry,
        sessionTracker: InferenceSessionTracker,
        usageService: UsageAccountingService,
        preferences: PreferencesStore
    ) {
        self.providerRegistry = providerRegistry
        self.sessionTracker = sessionTracker
        self.usageService = usageService
        self.preferences = preferences
    }

    public var isAnyGenerating: Bool {
        left.isGenerating || right.isGenerating
    }

    public func updateAvailableModels(_ models: [ModelDescriptor]) {
        self.availableModels = models
        if left.selectedModelID == nil, let first = models.first {
            left.selectedModelID = first.id
        }
        if right.selectedModelID == nil {
            right.selectedModelID = models.dropFirst().first?.id ?? models.first?.id
        }
    }

    public func model(for id: ModelID?) -> ModelDescriptor? {
        guard let id else { return nil }
        return availableModels.first(where: { $0.id == id })
    }

    /// Initiates a side-by-side run, gating cloud targets on explicit user confirmation and Local-Only Mode.
    public func requestComparisonRun() {
        guard !isShuttingDown else {
            errorBanner = LifecycleRejectionError.shuttingDown(operation: "comparison").localizedDescription
            return
        }
        errorBanner = nil
        let prompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        guard let leftModel = model(for: left.selectedModelID),
              let rightModel = model(for: right.selectedModelID) else {
            errorBanner = "Select both Model A and Model B before running a comparison."
            return
        }

        let cloudModels = [leftModel, rightModel].filter { $0.executionLocation == .cloud }
        if preferences.localOnlyMode && !cloudModels.isEmpty {
            errorBanner = "Strict Local-Only Mode is active. Cloud model(s) (\(cloudModels.map(\.displayName).joined(separator: ", "))) cannot be compared."
            return
        }

        if !cloudModels.isEmpty {
            pendingCloudTargetsSummary = cloudModels.map { "\($0.displayName) (\($0.providerName))" }.joined(separator: " and ")
            requiresCloudConfirmation = true
            return
        }

        executeComparison(leftModel: leftModel, rightModel: rightModel, prompt: prompt)
    }

    public func confirmCloudComparison() {
        requiresCloudConfirmation = false
        let prompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty,
              let leftModel = model(for: left.selectedModelID),
              let rightModel = model(for: right.selectedModelID) else { return }
        executeComparison(leftModel: leftModel, rightModel: rightModel, prompt: prompt)
    }

    public func stopAll() {
        stopLeft()
        stopRight()
    }

    public func stopLeft() {
        leftTask?.cancel()
        leftTask = nil
        if left.isGenerating { left.status = .cancelled }
        left.isGenerating = false
    }

    public func stopRight() {
        rightTask?.cancel()
        rightTask = nil
        if right.isGenerating { right.status = .cancelled }
        right.isGenerating = false
    }

    private func executeComparison(leftModel: ModelDescriptor, rightModel: ModelDescriptor, prompt: String) {
        stopAll()
        leftTask = startSide(isLeft: true, model: leftModel, prompt: prompt)
        rightTask = startSide(isLeft: false, model: rightModel, prompt: prompt)
    }

    private func startSide(isLeft: Bool, model: ModelDescriptor, prompt: String) -> Task<Void, Never> {
        let runID = UUID()
        updateSide(isLeft: isLeft) { state in
            state.runID = runID
            state.resultModelID = model.id
            state.content = ""
            state.reasoning = ""
            state.isGenerating = true
            state.status = .streaming
            state.errorMessage = nil
            state.metrics = nil
        }

        return Task { [weak self] in
            guard let self else { return }
            guard let provider = await self.providerRegistry.provider(for: model.id.providerID) else {
                self.updateSide(isLeft: isLeft, runID: runID) {
                    $0.isGenerating = false
                    $0.status = .failed
                    $0.errorMessage = InferenceError.providerNotConfigured(providerName: model.providerName).localizedDescription
                }
                return
            }

            if self.preferences.localOnlyMode && provider.executionLocation == .cloud {
                self.updateSide(isLeft: isLeft, runID: runID) {
                    $0.isGenerating = false
                    $0.status = .failed
                    $0.errorMessage = InferenceError.localOnlyModeBlocked(providerName: provider.displayName).localizedDescription
                }
                return
            }

            let reqID = UUID()
            let settings = GenerationSettings(
                temperature: self.temperature,
                contextLength: 4096,
                systemPrompt: self.systemPrompt,
                presetName: "Compare"
            )
            let req = InferenceRequest(
                requestID: reqID,
                conversationID: nil,
                modelID: model.id,
                messages: [InferenceMessage(role: .user, content: prompt)],
                settings: settings
            )

            await self.sessionTracker.beginSession(
                requestID: reqID,
                conversationID: nil,
                providerID: provider.providerID,
                providerName: provider.displayName,
                modelID: model.id,
                executionLocation: provider.executionLocation,
                clientLabel: isLeft ? "Synora Compare (A)" : "Synora Compare (B)"
            ) { [weak self] in
                Task { @MainActor [weak self] in
                    if isLeft { self?.stopLeft() } else { self?.stopRight() }
                }
            }
            self.onStateMutated?()

            var finalMetrics: InferenceMetrics?
            var finalStatus: MessageCompletionStatus = .completed
            var errText: String?
            var pendingContent = ""
            var pendingReasoning = ""
            var lastFlush = ContinuousClock.now

            // Grouped like Chat, so fast models do not redraw the page for every token.
            @MainActor func flush(force: Bool = false) {
                guard force || lastFlush.duration(to: .now) >= .milliseconds(30) else { return }
                guard !pendingContent.isEmpty || !pendingReasoning.isEmpty else { return }
                self.updateSide(isLeft: isLeft, runID: runID) {
                    $0.content += pendingContent
                    $0.reasoning += pendingReasoning
                }
                pendingContent = ""
                pendingReasoning = ""
                lastFlush = .now
            }

            do {
                for try await event in provider.stream(request: req) {
                    switch event {
                    case .textDelta(let delta):
                        pendingContent += delta
                        flush()
                    case .reasoningDelta(let r):
                        pendingReasoning += r
                        flush()
                    case .completed(var m):
                        if let cost = await self.usageService.estimateCost(
                            for: model,
                            modelName: model.id.modelName,
                            executionLocation: provider.executionLocation,
                            usage: m.usage
                        ) {
                            m.estimatedCostUSD = cost
                        }
                        finalMetrics = m
                    case .cancelled:
                        finalStatus = .cancelled
                    default:
                        break
                    }
                }
                if Task.isCancelled { finalStatus = .cancelled }
            } catch let err as InferenceError where err == .cancelled {
                finalStatus = .cancelled
            } catch is CancellationError {
                finalStatus = .cancelled
            } catch {
                finalStatus = .failed
                errText = error.localizedDescription
            }

            flush(force: true)
            self.updateSide(isLeft: isLeft, runID: runID) {
                $0.isGenerating = false
                $0.status = finalStatus
                $0.metrics = finalMetrics
                $0.errorMessage = errText
            }

            let sessionStatus: InferenceSessionStatus = switch finalStatus {
            case .completed, .streaming: .completed
            case .cancelled: .cancelled
            case .failed: .failed
            }
            await self.sessionTracker.finishSession(
                requestID: reqID,
                status: sessionStatus,
                metrics: finalMetrics,
                errorSummary: errText
            )

            if let usage = finalMetrics?.usage {
                let rec = UsageRecord(
                    requestID: reqID,
                    conversationID: nil,
                    providerID: provider.providerID,
                    providerName: provider.displayName,
                    modelID: model.id,
                    executionLocation: provider.executionLocation,
                    inputTokens: usage.inputTokens ?? 0,
                    outputTokens: usage.outputTokens ?? 0,
                    cachedTokens: usage.cachedTokens ?? 0,
                    reasoningTokens: usage.reasoningTokens ?? 0,
                    durationSeconds: finalMetrics?.totalDurationSeconds ?? 0,
                    estimatedCostUSD: finalMetrics?.estimatedCostUSD,
                    status: finalStatus
                )
                try? await self.usageService.record(rec)
            }
            self.onStateMutated?()
        }
    }

    private func updateSide(isLeft: Bool, runID: UUID? = nil, mutate: (inout ComparisonSideState) -> Void) {
        if let runID, runID != (isLeft ? left.runID : right.runID) { return }
        if isLeft {
            mutate(&left)
        } else {
            mutate(&right)
        }
    }
}

/// One measured value from both replies, and which side did better.
struct ComparisonMetric: Identifiable, Equatable {
    enum Side: Equatable { case left, right }

    let name: String
    let left: String?
    let right: String?
    let better: Side?
    var id: String { name }

    func value(for side: Side) -> String? { side == .left ? left : right }

    /// Rows appear once either side has a value. Only speed is judged: a longer or dearer reply is not simply worse.
    static func rows(left: InferenceMetrics?, right: InferenceMetrics?) -> [ComparisonMetric] {
        func row(_ name: String, _ value: (InferenceMetrics) -> Double?, _ format: (Double) -> String, lowerIsBetter: Bool? = nil) -> ComparisonMetric? {
            let (l, r) = (left.flatMap(value), right.flatMap(value))
            guard l != nil || r != nil else { return nil }
            var better: Side?
            if let lowerIsBetter, let l, let r, format(l) != format(r) { better = (l < r) == lowerIsBetter ? .left : .right }
            return ComparisonMetric(name: name, left: l.map(format), right: r.map(format), better: better)
        }
        return [
            row("Speed", \.tokensPerSecond, SynoraFormatter.tokensPerSecond, lowerIsBetter: false),
            row("First token", \.timeToFirstTokenSeconds, SynoraFormatter.duration, lowerIsBetter: true),
            row("Total time", \.totalDurationSeconds, SynoraFormatter.duration),
            row("Length", { $0.usage?.outputTokens.map(Double.init) }, { "\(Int($0)) tokens" }),
            row("Cost", { $0.estimatedCostUSD.map { NSDecimalNumber(decimal: $0).doubleValue } }, { "about \(SynoraFormatter.usd(Decimal($0)))" })
        ].compactMap { $0 }
    }
}
