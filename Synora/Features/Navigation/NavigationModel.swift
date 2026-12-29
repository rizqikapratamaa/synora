import Foundation

/// Sidebar groups (ADR-0051). Every `WorkspaceDestination` belongs to exactly one group.
public enum NavigationGroup: String, CaseIterable, Identifiable, Sendable {
    case create = "Create"
    case models = "Models"
    case insights = "Insights"
    case advanced = "Advanced"

    public var id: String { rawValue }

    public var destinations: [WorkspaceDestination] {
        switch self {
        case .create: [.chat, .voice, .transcribe, .compare]
        case .models: [.models, .providers, .runtimes]
        case .insights: [.overview, .sessions, .benchmarks, .resources, .usage, .logs]
        case .advanced: [.orchestrate, .settings]
        }
    }
}

extension WorkspaceDestination {
    public var group: NavigationGroup {
        NavigationGroup.allCases.first { $0.destinations.contains(self) } ?? .create
    }

    /// Extra words people may type in the Command Palette.
    var searchKeywords: String {
        switch self {
        case .chat: "conversation message ask"
        case .voice: "talk speak microphone"
        case .transcribe: "audio speech recording subtitles"
        case .compare: "side by side models"
        case .overview: "dashboard home status"
        case .models: "download install library catalog"
        case .providers: "api key cloud openai anthropic gemini openrouter"
        case .runtimes: "ollama llama.cpp mlx server start stop"
        case .sessions: "requests proxy activity"
        case .benchmarks: "speed throughput performance"
        case .orchestrate: "knowledge base rag tools mcp routing documents"
        case .resources: "memory ram cpu gpu swap disk"
        case .usage: "cost spend tokens budget billing"
        case .logs: "events errors debug"
        case .settings: "preferences privacy local-only design system"
        }
    }
}

// MARK: - Shell status

/// Everything the sidebar needs to say about the running system, derived from real state only.
struct ShellStatus: Equatable {
    struct Runtime: Equatable {
        let name: String
        let state: RuntimeLifecycleState
    }

    /// Something in a screen that needs the user, shown on its row or on its closed group.
    struct Attention: Equatable {
        let text: String
        let tone: StatusTone
    }

    var runtimes: [Runtime]
    var runtimeRequiresRestart = false
    var loadedModelCount = 0
    var memoryPressure: MemoryPressureLevel?
    var pendingApprovalCount = 0
    var exceedsBudget = false

    private var failedRuntime: Runtime? {
        runtimes.first { if case .failed = $0.state { true } else { false } }
    }

    var headline: String {
        if let failedRuntime { return "\(failedRuntime.name) has a problem" }
        for runtime in runtimes {
            if case .starting = runtime.state { return "Starting \(runtime.name)…" }
            if case .stopping = runtime.state { return "Stopping \(runtime.name)…" }
        }
        let running = runtimes.filter(\.state.isRunning)
        return switch running.count {
        case 0: "No runtime running"
        case 1: "\(running[0].name) running"
        default: "\(running.count) runtimes running"
        }
    }

    var detail: String {
        var parts: [String] = []
        if runtimes.contains(where: \.state.isRunning) {
            switch loadedModelCount {
            case 0: parts.append("no model")
            case 1: parts.append("1 model")
            default: parts.append("\(loadedModelCount) models")
            }
        }
        switch memoryPressure {
        case .normal: parts.append("memory normal")
        case .warning: parts.append("memory elevated")
        case .critical: parts.append("memory critical")
        case .unknown, nil: break
        }
        let joined = parts.joined(separator: ", ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    var tone: StatusTone {
        if failedRuntime != nil || memoryPressure == .critical { return .critical }
        if memoryPressure == .warning || runtimeRequiresRestart { return .warning }
        return runtimes.contains(where: \.state.isRunning) ? .positive : .neutral
    }

    func attention(for destination: WorkspaceDestination) -> Attention? {
        switch destination {
        case .runtimes:
            if failedRuntime != nil { return Attention(text: "Problem", tone: .critical) }
            return runtimeRequiresRestart ? Attention(text: "Restart", tone: .warning) : nil
        case .resources:
            return switch memoryPressure {
            case .critical: Attention(text: "Critical", tone: .critical)
            case .warning: Attention(text: "Elevated", tone: .warning)
            case .normal, .unknown, nil: nil
            }
        case .usage:
            return exceedsBudget ? Attention(text: "Over budget", tone: .warning) : nil
        case .orchestrate:
            return pendingApprovalCount > 0 ? Attention(text: "\(pendingApprovalCount) to approve", tone: .warning) : nil
        default:
            return nil
        }
    }

    /// The most urgent item in a group, so that closing a group never hides a warning.
    func attention(for group: NavigationGroup) -> Attention? {
        let items = group.destinations.compactMap { attention(for: $0) }
        return items.first { $0.tone == .critical } ?? items.first
    }
}

// MARK: - Conversation history

struct ConversationSection: Equatable, Identifiable {
    let title: String
    let conversations: [Conversation]
    var id: String { title }

    /// Groups by last activity: Today, Yesterday, Previous 7 days, Previous 30 days, then by month.
    static func sections(
        from conversations: [Conversation],
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> [ConversationSection] {
        let today = calendar.startOfDay(for: now)
        var order: [String] = []
        var buckets: [String: [Conversation]] = [:]
        for conversation in conversations.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let day = calendar.startOfDay(for: conversation.updatedAt)
            let age = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            let title: String
            switch age {
            case ...0: title = "Today"
            case 1: title = "Yesterday"
            case 2...7: title = "Previous 7 days"
            case 8...30: title = "Previous 30 days"
            default:
                var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar)
                style.timeZone = calendar.timeZone
                title = conversation.updatedAt.formatted(style.month(.wide).year())
            }
            if buckets[title] == nil { order.append(title) }
            buckets[title, default: []].append(conversation)
        }
        return order.map { ConversationSection(title: $0, conversations: buckets[$0] ?? []) }
    }
}

// MARK: - Command Palette

struct PaletteItem: Equatable, Identifiable {
    enum Action: Hashable {
        case newChat
        case newTemporaryChat
        case destination(WorkspaceDestination)
        case model(ModelID)
        case conversation(UUID)
    }

    let action: Action
    let title: String
    let detail: String
    let symbol: String
    /// Set for models, so the row can show where they run.
    var isLocal: Bool?
    var keywords = ""

    var id: Action { action }
}

enum CommandPaletteIndex {
    static let resultLimit = 50

    static func items(
        query: String,
        conversations: [Conversation],
        models: [ModelDescriptor],
        recentModelKeys: [String] = [],
        localOnlyMode: Bool
    ) -> [PaletteItem] {
        let actions = [
            PaletteItem(action: .newChat, title: "New Chat", detail: "Action", symbol: "square.and.pencil", keywords: "start conversation"),
            PaletteItem(action: .newTemporaryChat, title: "New Temporary Chat", detail: "Not saved", symbol: "eye.slash", keywords: "private start conversation")
        ]
        let screens = NavigationGroup.allCases.flatMap(\.destinations).map {
            PaletteItem(action: .destination($0), title: $0.rawValue, detail: "Screen", symbol: $0.symbolName, keywords: $0.searchKeywords)
        }
        // Same visibility rule as the model selector: Local-Only Mode hides cloud models.
        let visibleModels = models.filter { !(localOnlyMode && $0.executionLocation == .cloud) }
        let modelItems = visibleModels.map { model in
            let isLocal = model.executionLocation == .local
            return PaletteItem(
                action: .model(model.id),
                title: model.displayName,
                detail: model.providerName,
                symbol: LocationLabel.symbol(isLocal: isLocal),
                isLocal: isLocal,
                keywords: "model \(isLocal ? "local" : "cloud") \(model.family ?? "")"
            )
        }
        let chats = conversations.map {
            PaletteItem(action: .conversation($0.id), title: $0.title, detail: "Chat", symbol: "bubble.left")
        }

        let terms = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else {
            let recency = Dictionary(recentModelKeys.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            let recentFirst = zip(visibleModels, modelItems)
                .map { (rank: recency[$0.id.canonicalKey] ?? Int.max, item: $1) }
                .enumerated()
                .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
                .map(\.element.item)
            return actions + chats.prefix(4) + recentFirst.prefix(4) + screens
        }

        return (screens + actions + modelItems + chats)
            .enumerated()
            .compactMap { offset, item in score(item, terms: terms).map { (score: $0, offset: offset, item: item) } }
            .sorted { ($0.score, $0.offset) < ($1.score, $1.offset) }
            .prefix(resultLimit)
            .map(\.item)
    }

    /// Lower is better. Nil when any typed word is missing.
    private static func score(_ item: PaletteItem, terms: [String]) -> Int? {
        let title = fold(item.title)
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let extra = fold("\(item.detail) \(item.keywords)").split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var total = 0
        for (index, term) in terms.enumerated() {
            if index == 0 && title.hasPrefix(term) { continue }
            if words.contains(where: { $0.hasPrefix(term) }) { total += 1 }
            else if title.contains(term) { total += 2 }
            else if extra.contains(where: { $0.hasPrefix(term) }) { total += 4 }
            else { return nil }
        }
        return total
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

// MARK: - Container integration

extension AppContainer {
    var shellStatus: ShellStatus {
        ShellStatus(
            runtimes: [
                .init(name: "Ollama", state: runtimeState),
                .init(name: "llama.cpp", state: llamaCppState),
                .init(name: "MLX", state: mlxState)
            ],
            runtimeRequiresRestart: runtimeRequiresRestart,
            loadedModelCount: loadedModels.count,
            memoryPressure: latestResourceSnapshot?.memoryPressure,
            pendingApprovalCount: pendingToolRequests.count,
            exceedsBudget: usageSummary?.exceedsMonthlyBudget ?? false
        )
    }

    public func startChat(temporary: Bool) {
        chatViewModel.startNewConversation(temporary: temporary)
        selectedDestination = .chat
    }

    /// Opens a saved conversation. Reopening the current one only navigates, because
    /// `selectConversation` would stop a reply that is still being written.
    func openConversation(_ id: UUID) {
        if chatViewModel.activeConversationID != id,
           let conversation = chatViewModel.conversations.first(where: { $0.id == id }) {
            chatViewModel.selectConversation(conversation)
        }
        selectedDestination = .chat
    }

    func perform(_ action: PaletteItem.Action) {
        isCommandPaletteVisible = false
        switch action {
        case .newChat: startChat(temporary: false)
        case .newTemporaryChat: startChat(temporary: true)
        case .destination(let destination): selectedDestination = destination
        case .conversation(let id): openConversation(id)
        case .model(let id):
            // Chat hosts the local-to-cloud consent dialog, so go there first.
            selectedDestination = .chat
            if let model = chatViewModel.availableModels.first(where: { $0.id == id }) {
                chatViewModel.requestModelSelection(model)
            }
        }
    }
}
