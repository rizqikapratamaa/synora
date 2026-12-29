import Foundation
import Observation
import Testing
@testable import SynoraCore

@Suite("App shell: navigation, history and Command Palette")
struct NavigationShellTests {
    private let localModel = ModelDescriptor(
        id: ModelID(providerID: .ollama, modelName: "gemma3:4b"),
        providerName: "Ollama (Local)", providerKind: .ollama, executionLocation: .local, installStatus: .installed
    )
    private let cloudModel = ModelDescriptor(
        id: ModelID(providerID: .anthropic, modelName: "sample-cloud-model"),
        providerName: "Anthropic", providerKind: .anthropic, executionLocation: .cloud, installStatus: .cloudAvailable
    )

    @MainActor private func makeContainer(_ preferences: PreferencesStore? = nil, test: String = #function) throws -> AppContainer {
        AppContainer(
            database: try SQLiteDatabase(path: ":memory:"),
            preferences: preferences ?? makePreferences(test),
            credentialStore: InMemoryCredentialStore(),
            httpClient: MockHTTPClient(),
            processRegistryStorageURL: nil
        )
    }

    /// One settings domain per test, cleared first, so repeated runs do not pile up files.
    private func makePreferences(_ test: String = #function) -> PreferencesStore {
        let suiteName = "dev.synora.tests.navigation.\(test.prefix { $0 != "(" })"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return PreferencesStore(defaults: defaults)
    }

    private func conversation(_ title: String, daysAgo: Int = 0, now: Date = Date()) -> Conversation {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!
        return Conversation(title: title, createdAt: date, updatedAt: date)
    }

    // MARK: Groups

    @Test("Every screen belongs to exactly one sidebar group")
    func groupsCoverEveryScreen() {
        let grouped = NavigationGroup.allCases.flatMap(\.destinations)
        #expect(grouped.count == WorkspaceDestination.allCases.count)
        #expect(Set(grouped) == Set(WorkspaceDestination.allCases))
    }

    @Test("Only Create starts open, going to a screen opens its group, and the choice is remembered")
    @MainActor func groupExpansion() throws {
        let preferences = makePreferences()
        let container = try makeContainer(preferences)
        #expect(container.expandedNavigationGroups == [.create])
        container.isCommandPaletteVisible = true
        container.selectedDestination = .logs
        #expect(container.expandedNavigationGroups == [.create, .insights])
        #expect(!container.isCommandPaletteVisible)
        container.expandedNavigationGroups.remove(.create)
        #expect(try makeContainer(preferences).expandedNavigationGroups == [.insights])
    }

    // MARK: Status

    @Test("Status text covers every runtime, not only Ollama")
    func statusHeadline() {
        let running = RuntimeLifecycleState.running(ownership: .externalAttachOnly, pid: nil, version: nil)
        var status = ShellStatus(runtimes: [.init(name: "Ollama", state: .stopped), .init(name: "MLX", state: .stopped)])
        #expect(status.headline == "No runtime running")
        #expect(status.detail.isEmpty)
        #expect(status.tone == .neutral)

        status.runtimes[1] = .init(name: "MLX", state: running)
        status.loadedModelCount = 1
        status.memoryPressure = .normal
        #expect(status.headline == "MLX running")
        #expect(status.detail == "1 model, memory normal")
        #expect(status.tone == .positive)

        status.runtimes[0] = .init(name: "Ollama", state: running)
        #expect(status.headline == "2 runtimes running")
        status.runtimes[0] = .init(name: "Ollama", state: .failed(message: "exit 1"))
        #expect(status.headline == "Ollama has a problem")
        #expect(status.tone == .critical)
    }

    @Test("A closed group surfaces its most urgent warning")
    func groupAttention() {
        var status = ShellStatus(runtimes: [])
        #expect(NavigationGroup.allCases.allSatisfy { status.attention(for: $0) == nil })
        status.exceedsBudget = true
        #expect(status.attention(for: .insights)?.text == "Over budget")
        status.memoryPressure = .critical
        #expect(status.attention(for: .insights)?.text == "Critical")
        status.pendingApprovalCount = 2
        #expect(status.attention(for: .advanced)?.text == "2 to approve")
        status.memoryPressure = .unknown
        #expect(status.attention(for: .resources) == nil)
    }

    // MARK: History

    @Test("History is grouped by last activity, newest first")
    func historySections() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 0, minute: 30))!
        func at(_ title: String, _ seconds: TimeInterval) -> Conversation {
            let date = now.addingTimeInterval(-seconds)
            return Conversation(title: title, createdAt: date, updatedAt: date)
        }
        let day: TimeInterval = 86_400
        let sections = ConversationSection.sections(
            from: [at("old", 70 * day), at("week", 5 * day), at("now", 60), at("late last night", 3_600), at("month", 20 * day)],
            now: now, calendar: calendar, locale: Locale(identifier: "en_US")
        )
        #expect(sections.map(\.title) == ["Today", "Yesterday", "Previous 7 days", "Previous 30 days", "October 2026"])
        #expect(sections.map { $0.conversations[0].title } == ["now", "late last night", "week", "month", "old"])
    }

    // MARK: Command Palette

    private func search(_ query: String, chats: [Conversation] = [], localOnly: Bool = false) -> [PaletteItem] {
        CommandPaletteIndex.items(query: query, conversations: chats, models: [localModel, cloudModel], localOnlyMode: localOnly)
    }

    @Test("Every screen is reachable by its name, and common words find the right one")
    func paletteFindsScreens() {
        for destination in WorkspaceDestination.allCases {
            #expect(search(destination.rawValue).first?.action == .destination(destination), "\(destination.rawValue)")
        }
        #expect(search("api key").first?.action == .destination(.providers))
        #expect(search("knowledge base").first?.action == .destination(.orchestrate))
        #expect(search("log").map(\.action) == [.destination(.logs)])
        #expect(search("zzzz").isEmpty)
        #expect(Set(search("").map(\.action)).isSuperset(of: WorkspaceDestination.allCases.map { .destination($0) }))
    }

    @Test("Chats and models are found, ignoring case and accents")
    func paletteFindsChatsAndModels() {
        let chat = conversation("Résumé draft", daysAgo: 400)
        #expect(search("resume", chats: [chat]).first?.action == .conversation(chat.id))
        #expect(search("GEMMA").first?.action == .model(localModel.id))
        #expect(search("gemma").first?.isLocal == true)
    }

    @Test("Local-Only Mode hides cloud models from the palette")
    func paletteRespectsLocalOnly() {
        #expect(search("sample-cloud").first?.action == .model(cloudModel.id))
        #expect(search("sample-cloud", localOnly: true).isEmpty)
        #expect(!search("", localOnly: true).contains { $0.isLocal == false })
    }

    @Test("Choosing a cloud model for a local chat still asks for consent and changes nothing first")
    @MainActor func paletteKeepsCloudConsent() throws {
        let container = try makeContainer()
        let viewModel = container.chatViewModel
        viewModel.updateAvailableModels([localModel, cloudModel])
        viewModel.activeConversation.selectedModelID = localModel.id
        viewModel.activeConversation.messages = [
            ChatMessage(conversationID: viewModel.activeConversation.id, role: .user, content: "private note")
        ]
        container.selectedDestination = .logs
        container.perform(.model(cloudModel.id))
        #expect(container.selectedDestination == .chat)
        #expect(viewModel.pendingCloudTransfer?.targetModel.id == cloudModel.id)
        #expect(viewModel.activeConversation.selectedModelID == localModel.id)
        #expect(viewModel.activeConversation.privacyClassification == .localOnly)
    }

    @Test("Reopening the current chat keeps its live content and does not stop the reply")
    @MainActor func reopeningCurrentChat() throws {
        let container = try makeContainer()
        let viewModel = container.chatViewModel
        let saved = conversation("Saved")
        viewModel.conversations = [saved]
        container.openConversation(saved.id)
        viewModel.activeConversation.title = "Newer than the saved copy"
        viewModel.isGenerating = true
        container.selectedDestination = .models
        container.openConversation(saved.id)
        #expect(container.selectedDestination == .chat)
        #expect(viewModel.isGenerating)
        #expect(viewModel.activeConversation.title == "Newer than the saved copy")
    }

    @Test("Streaming text does not notify views that only watch which chat is open")
    @MainActor func streamingDoesNotInvalidateSidebar() throws {
        final class Flag: @unchecked Sendable { var changed = false }
        let viewModel = try makeContainer().chatViewModel
        let flag = Flag()
        withObservationTracking { _ = viewModel.activeConversationID } onChange: { flag.changed = true }
        viewModel.activeConversation.messages.append(
            ChatMessage(conversationID: viewModel.activeConversation.id, role: .assistant, content: "token")
        )
        viewModel.activeConversation.messages[0].content += " token"
        #expect(!flag.changed)
        viewModel.startNewConversation(temporary: true)
        #expect(flag.changed)
        #expect(viewModel.activeConversationID == viewModel.activeConversation.id)
    }

    // MARK: Keyboard

    @Test("Arrow keys stop at both ends of a list")
    func keyboardMovement() {
        let rows = ["a", "b", "c"]
        #expect(KeyboardListMove.target(from: nil, in: rows, by: 1) == "a")
        #expect(KeyboardListMove.target(from: nil, in: rows, by: -1) == "c")
        #expect(KeyboardListMove.target(from: "a", in: rows, by: 1) == "b")
        #expect(KeyboardListMove.target(from: "a", in: rows, by: -1) == "a")
        #expect(KeyboardListMove.target(from: "b", in: rows, by: .max / 2) == "c")
        #expect(KeyboardListMove.target(from: "gone", in: rows, by: 1) == "a")
        #expect(KeyboardListMove.target(from: "a", in: [], by: 1) == nil)
    }
}
