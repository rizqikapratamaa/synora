import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct OrchestrateView: View {
    @Bindable var container: AppContainer

    @State private var selectedTab: OrchestrateTab = .knowledgeBase
    @State private var kbSearchQuery = ""
    @State private var kbSearchHits: [KnowledgeSearchHit] = []

    @State private var newMCPName = ""
    @State private var newMCPExecPath = ""
    @State private var newMCPArgs = ""

    @State private var testReadFilePath = ""
    @State private var testKBQuery = ""

    private enum OrchestrateTab: String, CaseIterable, Identifiable {
        case knowledgeBase = "Knowledge Base (RAG)"
        case permissions = "Tools & Permissions"
        case mcp = "MCP Servers"
        case routing = "Smart Routing"
        var id: String { rawValue }
    }

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SectionHeader(
                    "Orchestrate",
                    subtitle: "Local RAG knowledge base, capability-bounded tools (ADR-0023), local stdio MCP servers, and opt-in smart routing."
                )

                Picker("Section", selection: $selectedTab) {
                    ForEach(OrchestrateTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 560)

                if let err = container.lastErrorBanner {
                    ErrorBanner(title: "Orchestration Notice", message: err, onDismiss: { container.lastErrorBanner = nil })
                }
            }
            .padding(SynoraTokens.Spacing.lg)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
                    switch selectedTab {
                    case .knowledgeBase:
                        knowledgeBaseSection
                    case .permissions:
                        permissionsAndToolsSection
                    case .mcp:
                        mcpServersSection
                    case .routing:
                        smartRoutingSection
                    }
                }
                .padding(SynoraTokens.Spacing.lg)
            }
        }
    }

    // MARK: - Local RAG Knowledge Base

    private var knowledgeBaseSection: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader(
                        "Local Document Ingestion",
                        subtitle: "Stored locally in SQLite v4. Works offline with BM25 lexical search or optional Ollama `/api/embed` vectors."
                    ) {
                        Button("Add Document…") { pickKnowledgeDocument() }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                    }

                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Text("Optional Ollama Embedding Model:")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                        TextField("e.g. nomic-embed-text (leave blank for offline BM25)", text: $container.kbEmbeddingModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                        Spacer()
                        Text("\(container.kbDocuments.count) document(s)")
                            .font(SynoraTokens.Typography.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if container.kbDocuments.isEmpty {
                EmptyStateView(
                    symbol: "books.vertical",
                    title: "Local Knowledge Base Is Empty",
                    message: "Ingest Markdown, text, or source code files locally (max 5 MB each). Enable \"Local KB\" in the Chat composer to retrieve cited excerpts offline.",
                    actionTitle: "Add Document…",
                    action: { pickKnowledgeDocument() }
                )
            } else {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        Text("Indexed Documents").font(SynoraTokens.Typography.cardTitle)
                        ForEach(container.kbDocuments) { doc in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.title).font(SynoraTokens.Typography.callout.weight(.medium))
                                    HStack(spacing: 8) {
                                        Text("\(doc.chunkCount) chunks · \(SynoraFormatter.diskBytes(Int64(doc.byteCount)))")
                                        CapabilityBadge(doc.embeddingModel.map { "Vector: \($0)" } ?? "Lexical BM25")
                                    }
                                    .font(SynoraTokens.Typography.micro)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                SynoraIconButton(systemImage: "trash", label: "Remove Document", role: .destructive) {
                                    Task { await container.deleteKnowledgeDocument(id: doc.id) }
                                }
                            }
                            Divider()
                        }
                    }
                }

                // Live Retrieval Tester
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        Text("Test Local Retrieval").font(SynoraTokens.Typography.cardTitle)
                        HStack(spacing: SynoraTokens.Spacing.sm) {
                            TextField("Search indexed excerpts…", text: $kbSearchQuery)
                                .textFieldStyle(.roundedBorder)
                            Button("Search") {
                                Task {
                                    let embed = container.kbEmbeddingModel.isEmpty ? nil : container.kbEmbeddingModel
                                    kbSearchHits = (try? await container.knowledgeBaseService.search(
                                        query: kbSearchQuery,
                                        topK: 4,
                                        embeddingModel: embed
                                    )) ?? []
                                }
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                            .disabled(kbSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        ForEach(kbSearchHits) { hit in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(hit.documentTitle) · Chunk \(hit.chunkIndex + 1)")
                                        .font(SynoraTokens.Typography.caption.weight(.semibold))
                                    CapabilityBadge(hit.method.rawValue, tint: SynoraTokens.Colors.info)
                                    Spacer()
                                    Text(String(format: "Score %.2f", hit.score))
                                        .font(SynoraTokens.Typography.micro.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(hit.content)
                                    .font(SynoraTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(SynoraTokens.Colors.subtleFill))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Capability-Bounded Tools & Permissions (ADR-0023)

    private var permissionsAndToolsSection: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: 4) {
                    Label("ADR-0023 Safety Guardrails Active", systemImage: "checkmark.shield.fill")
                        .font(SynoraTokens.Typography.cardTitle)
                        .foregroundStyle(SynoraTokens.Colors.success)
                    Text("No tool can run shell commands, write arbitrary files, or access macOS Keychain API credentials. Every tool call requires explicit user approval and is recorded in the audit log.")
                        .font(SynoraTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Authorized read-only directories
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader("Authorized Read-Only Directories", subtitle: "Files outside these directories (and sensitive paths like .ssh/.env) are always blocked.") {
                        Button("Grant Folder…") { pickAuthorizedDirectory() }
                            .buttonStyle(SynoraSecondaryButtonStyle())
                    }
                    if container.allowedToolDirectories.isEmpty {
                        Text("No folders granted yet. `synora_read_file` is blocked until you authorize a directory.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(container.allowedToolDirectories, id: \.self) { dir in
                            HStack {
                                Text(dir).font(SynoraTokens.Typography.code)
                                Spacer()
                                SynoraIconButton(systemImage: "xmark.circle", label: "Revoke Directory", role: .destructive) {
                                    Task { await container.removeAllowedToolDirectory(dir) }
                                }
                            }
                        }
                    }
                }
            }

            // Built-in safe tools with manual permission-gated test triggers
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    Text("Built-In Safe Read-Only Tools").font(SynoraTokens.Typography.cardTitle)
                    ForEach(ToolPermissionEngine.builtInToolDefinitions) { tool in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(tool.name).font(SynoraTokens.Typography.code)
                                    CapabilityBadge("Read-Only", tint: SynoraTokens.Colors.success)
                                }
                                Text(tool.description).font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if tool.name == "synora_system_snapshot" {
                                Button("Request Run") {
                                    Task { await container.queueBuiltInToolRequest(tool: tool, arguments: [:]) }
                                }
                                .buttonStyle(SynoraSecondaryButtonStyle())
                            }
                        }
                        Divider()
                    }

                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        TextField("Test synora_read_file path…", text: $testReadFilePath)
                            .textFieldStyle(.roundedBorder)
                        Button("Request File Read") {
                            let tool = ToolPermissionEngine.builtInToolDefinitions.first { $0.name == "synora_read_file" }!
                            Task { await container.queueBuiltInToolRequest(tool: tool, arguments: ["path": testReadFilePath]) }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())
                        .disabled(testReadFilePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }

            // Pending Approval Queue
            if !container.pendingToolRequests.isEmpty {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Pending Tool Approvals (\(container.pendingToolRequests.count))")
                        ForEach(container.pendingToolRequests) { req in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(req.toolName).font(SynoraTokens.Typography.code)
                                    StatusBadge(req.status.label, tone: .warning)
                                    Spacer()
                                    Button("Deny") {
                                        Task { await container.denyToolRequest(id: req.id) }
                                    }
                                    .buttonStyle(SynoraDestructiveButtonStyle())

                                    Button("Approve & Run") {
                                        Task { await container.approveToolRequest(id: req.id, rememberForSession: false) }
                                    }
                                    .buttonStyle(SynoraPrimaryButtonStyle())
                                }
                                if !req.arguments.isEmpty {
                                    Text("Arguments: \(req.arguments.description)")
                                        .font(SynoraTokens.Typography.micro.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Divider()
                        }
                    }
                }
            }

            // Audit Trail
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader("Tool Execution Audit Trail (\(container.toolAuditTrail.count))")
                    if container.toolAuditTrail.isEmpty {
                        Text("Approved, denied, and executed tool calls appear here.")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(container.toolAuditTrail.prefix(15)) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(entry.toolName).font(SynoraTokens.Typography.code)
                                    StatusBadge(
                                        entry.status.label,
                                        tone: entry.status == .executed ? .positive : (entry.status == .denied ? .warning : .critical)
                                    )
                                    Spacer()
                                    Text(entry.requestedAt, style: .time)
                                        .font(SynoraTokens.Typography.micro.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if let output = entry.outputSummary, !output.isEmpty {
                                    Text(output)
                                        .font(SynoraTokens.Typography.micro.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(4)
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Local STDIO MCP Servers

    private var mcpServersSection: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader(
                        "Register Local STDIO MCP Server",
                        subtitle: "Launches validated executables with structured arguments and scrubbed environments (Keychain API keys are never exposed)."
                    )
                    TextField("Display Name (e.g. Local Git MCP)", text: $newMCPName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Executable Path (absolute, e.g. /opt/homebrew/bin/node)", text: $newMCPExecPath)
                        .textFieldStyle(.roundedBorder)
                    TextField("Arguments (space-separated, optional)", text: $newMCPArgs)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Spacer()
                        Button("Add MCP Server") {
                            let name = newMCPName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let path = newMCPExecPath.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty, !path.isEmpty else { return }
                            let args = newMCPArgs.split(separator: " ").map(String.init)
                            container.addMCPServer(MCPServerConfig(displayName: name, executablePath: path, arguments: args))
                            newMCPName = ""
                            newMCPExecPath = ""
                            newMCPArgs = ""
                        }
                        .buttonStyle(SynoraPrimaryButtonStyle())
                        .disabled(newMCPName.isEmpty || newMCPExecPath.isEmpty)
                    }
                }
            }

            if container.mcpServers.isEmpty {
                EmptyStateView(
                    symbol: "puzzlepiece.extension",
                    title: "No MCP Servers Configured",
                    message: "Add a local stdio MCP server above to discover its JSON-RPC tools under Synora's explicit approval workflow."
                )
            } else {
                ForEach(container.mcpServers) { server in
                    SurfaceCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.displayName).font(SynoraTokens.Typography.cardTitle)
                                Text("\(server.executablePath) \(server.arguments.joined(separator: " "))")
                                    .font(SynoraTokens.Typography.micro.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Discover Tools") {
                                Task { await container.discoverMCPTools(for: server) }
                            }
                            .buttonStyle(SynoraSecondaryButtonStyle())

                            SynoraIconButton(systemImage: "trash", label: "Remove MCP Server", role: .destructive) {
                                container.removeMCPServer(id: server.id)
                            }
                        }
                    }
                }
            }

            if !container.discoveredMCPTools.isEmpty {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        SectionHeader("Discovered MCP Tools (\(container.discoveredMCPTools.count))")
                        ForEach(container.discoveredMCPTools) { tool in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name).font(SynoraTokens.Typography.code)
                                    Text(tool.description).font(SynoraTokens.Typography.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                CapabilityBadge(tool.serverName, tint: .purple)
                            }
                            Divider()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Opt-In Smart Routing

    private var smartRoutingSection: some View {
        let pressure = container.latestResourceSnapshot?.memoryPressure ?? .normal
        let recommendation = container.modelRouter.recommendModel(
            availableModels: container.catalogModels,
            conversation: container.chatViewModel.activeConversation,
            localOnlyMode: container.localOnlyMode,
            memoryPressure: pressure,
            requiredContextTokens: container.chatViewModel.contextAssessment.estimatedPromptTokens,
            allowCloudRecommendations: !container.localOnlyMode
        )

        return VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    SectionHeader(
                        "Privacy-Aware Model Routing",
                        subtitle: "Manual model selection is always the default. Opt-in recommendations never silently transmit local conversations to billable cloud APIs."
                    )
                    Toggle("Enable opt-in Smart Routing recommendations", isOn: $container.optInAutoRouting)
                    LabeledContent("Strict Local-Only Mode", value: container.localOnlyMode ? "Active (Cloud Blocked)" : "Off")
                    LabeledContent("Current Memory Pressure", value: pressure.label)
                }
            }

            SurfaceCard {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                    Text("Live Routing Recommendation").font(SynoraTokens.Typography.cardTitle)
                    if let rec = recommendation {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(rec.model.displayName).font(SynoraTokens.Typography.callout.weight(.semibold))
                                    CapabilityBadge(rec.model.providerName)
                                    CapabilityBadge(rec.model.executionLocation.displayName)
                                }
                                Text(rec.reason)
                                    .font(SynoraTokens.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Apply to Active Chat") {
                                container.chatViewModel.requestModelSelection(rec.model)
                                container.selectedDestination = .chat
                            }
                            .buttonStyle(SynoraPrimaryButtonStyle())
                        }
                    } else {
                        Text("No eligible model available under current privacy and runtime constraints.")
                            .font(SynoraTokens.Typography.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - File Pickers

    private func pickKnowledgeDocument() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.plainText, .sourceCode, .json, .yaml, .commaSeparatedText]
        if panel.runModal() == .OK {
            for url in panel.urls {
                Task { await container.ingestKnowledgeFile(url: url) }
            }
        }
    }

    private func pickAuthorizedDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            Task { await container.addAllowedToolDirectory(url.path) }
        }
    }
}
