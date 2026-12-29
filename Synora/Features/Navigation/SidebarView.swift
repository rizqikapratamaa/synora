import SwiftUI

/// Sidebar: actions, grouped screens, chat history and system status (ADR-0051).
struct SidebarView: View {
    let container: AppContainer
    let onRename: (Conversation) -> Void

    var body: some View {
        VStack(spacing: 0) {
            SidebarActions(container: container)
            SidebarNavigation(container: container)
            Divider()
                .padding(.horizontal, SynoraTokens.Spacing.lg)
                .padding(.vertical, SynoraTokens.Spacing.md)
            SidebarHistory(container: container, onRename: onRename)
            SidebarStatusFooter(container: container)
        }
    }
}

private struct SidebarActions: View {
    let container: AppContainer

    var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            Button {
                container.startChat(temporary: false)
            } label: {
                SynoraRow("New Chat", symbol: "square.and.pencil", symbolColor: SynoraTokens.Colors.accent)
            }
            .help("New Chat (⌘N)")

            Button {
                container.isCommandPaletteVisible = true
            } label: {
                Text("⌘K")
                    .font(SynoraTokens.Typography.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, SynoraTokens.Spacing.sm)
                    .frame(height: SynoraTokens.Size.compactButtonHeight)
                    .background(
                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.badge, style: .continuous)
                            .fill(SynoraTokens.Colors.controlFill)
                    )
            }
            .help("Go to any screen, chat or model")
            .accessibilityLabel("Command Palette")
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.bottom, SynoraTokens.Spacing.xs)
    }
}

// MARK: - Screens

private struct SidebarNavigation: View {
    enum Row: Hashable {
        case group(NavigationGroup)
        case destination(WorkspaceDestination)
    }

    let container: AppContainer
    @State private var cursor: Row?
    @Namespace private var selection

    private var rows: [Row] {
        NavigationGroup.allCases.flatMap { group in
            [.group(group)] + (isExpanded(group) ? group.destinations.map(Row.destination) : [])
        }
    }

    /// Natural height, so the list takes only what it needs and scrolls when the window is short.
    private var contentHeight: CGFloat {
        CGFloat(rows.count) * (SynoraTokens.Size.row + SynoraTokens.Spacing.xxxs)
    }

    var body: some View {
        let status = container.shellStatus
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                    ForEach(NavigationGroup.allCases) { group in
                        header(group, status: status)
                        if isExpanded(group) {
                            ForEach(group.destinations) { destination in
                                row(destination, status: status)
                            }
                            .synoraTransition(.fade)
                        }
                    }
                }
                .padding(.horizontal, SynoraTokens.Spacing.md)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: cursor) { _, row in
                if let row { proxy.scrollTo(row) }
            }
        }
        .frame(maxHeight: contentHeight)
        .layoutPriority(1)
        .synoraAnimation(.standard, value: container.selectedDestination)
        .synoraAnimation(.standard, value: container.expandedNavigationGroups)
        .keyboardList(
            cursor: $cursor,
            initial: .destination(container.selectedDestination),
            items: { rows },
            onExpand: { row, expanded in
                if case .group(let group) = row { setExpanded(group, expanded) }
            },
            onActivate: { row in
                switch row {
                case .group(let group): setExpanded(group, !isExpanded(group))
                case .destination(let destination): container.selectedDestination = destination
                }
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Screens")
    }

    private func isExpanded(_ group: NavigationGroup) -> Bool {
        container.expandedNavigationGroups.contains(group)
    }

    private func setExpanded(_ group: NavigationGroup, _ expanded: Bool) {
        if expanded {
            container.expandedNavigationGroups.insert(group)
        } else {
            container.expandedNavigationGroups.remove(group)
        }
    }

    private func header(_ group: NavigationGroup, status: ShellStatus) -> some View {
        let expanded = isExpanded(group)
        let holdsSelection = !expanded && container.selectedDestination.group == group
        let attention = expanded ? nil : status.attention(for: group)
        return Button {
            setExpanded(group, !expanded)
        } label: {
            HStack(spacing: SynoraTokens.Spacing.xxs) {
                Text(group.rawValue)
                    .font(SynoraTokens.Typography.caption.weight(.semibold))
                    .foregroundStyle(holdsSelection ? SynoraTokens.Colors.accent : Color.secondary)
                Image(systemName: "chevron.right")
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
                Spacer(minLength: SynoraTokens.Spacing.xxs)
                if let attention {
                    StatusBadge(attention.text, tone: attention.tone)
                        .synoraTransition(.fade)
                }
            }
            .padding(.horizontal, SynoraTokens.Spacing.sm)
            .frame(height: SynoraTokens.Size.row)
            .overlay {
                if cursor == .group(group) {
                    RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                        .strokeBorder(SynoraTokens.Colors.accent, lineWidth: SynoraTokens.Size.focusRing)
                }
            }
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .id(Row.group(group))
        .accessibilityLabel([group.rawValue, attention?.text].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ destination: WorkspaceDestination, status: ShellStatus) -> some View {
        let selected = container.selectedDestination == destination
        return Button {
            container.selectedDestination = destination
        } label: {
            SynoraRow(
                destination.rawValue,
                symbol: destination.symbolName,
                isSelected: selected,
                isFocused: cursor == .destination(destination)
            ) {
                trailing(for: destination, status: status)
            }
            .background {
                if selected {
                    SynoraSelectionHighlight()
                        .matchedGeometryEffect(id: "selection", in: selection)
                }
            }
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .id(Row.destination(destination))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func trailing(for destination: WorkspaceDestination, status: ShellStatus) -> some View {
        if let attention = status.attention(for: destination) {
            StatusBadge(attention.text, tone: attention.tone)
        } else if destination == .models, !container.catalogModels.isEmpty {
            count(container.catalogModels.count, label: "models")
        } else if destination == .sessions, !container.activeSessions.isEmpty {
            count(container.activeSessions.count, label: "active")
        }
    }

    private func count(_ value: Int, label: String) -> some View {
        Text("\(value)")
            .font(SynoraTokens.Typography.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .contentTransition(.numericText())
            .accessibilityLabel("\(value) \(label)")
    }
}

// MARK: - Chat history

private struct SidebarHistory: View {
    let container: AppContainer
    let onRename: (Conversation) -> Void
    @State private var cursor: UUID?
    @State private var today = Date()

    var body: some View {
        let viewModel = container.chatViewModel
        let sections = ConversationSection.sections(from: viewModel.filteredConversations, now: today)
        VStack(spacing: SynoraTokens.Spacing.xs) {
            SynoraSearchField("Search chats", text: Binding(
                get: { viewModel.searchQuery },
                set: { viewModel.searchQuery = $0 }
            ))
            .padding(.horizontal, SynoraTokens.Spacing.md)

            if sections.isEmpty {
                Text(viewModel.searchQuery.isEmpty ? "Your chats will appear here." : "No chats match your search.")
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .padding(SynoraTokens.Spacing.lg)
                Spacer(minLength: 0)
            } else {
                list(sections)
            }
        }
        .frame(minHeight: 170, maxHeight: .infinity, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            today = Date()
        }
    }

    private func list(_ sections: [ConversationSection]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(SynoraTokens.Typography.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, SynoraTokens.Spacing.sm)
                            .padding(.top, SynoraTokens.Spacing.sm)
                            .padding(.bottom, SynoraTokens.Spacing.xxxs)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.conversations) { conversation in
                            row(conversation)
                        }
                    }
                }
                .padding(.horizontal, SynoraTokens.Spacing.md)
                .padding(.bottom, SynoraTokens.Spacing.sm)
            }
            .onChange(of: cursor) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .keyboardList(
            cursor: $cursor,
            initial: container.chatViewModel.activeConversationID,
            items: { sections.flatMap(\.conversations).map(\.id) },
            onActivate: { container.openConversation($0) }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chat history")
    }

    private func row(_ conversation: Conversation) -> some View {
        let selected = container.selectedDestination == .chat
            && container.chatViewModel.activeConversationID == conversation.id
        let isLocal = conversation.privacyClassification == .localOnly
        let model = conversation.selectedModelID?.modelName ?? "No model"
        return Button {
            container.openConversation(conversation.id)
        } label: {
            SynoraRow(conversation.title, isSelected: selected, isFocused: cursor == conversation.id) {
                if !isLocal {
                    Image(systemName: LocationLabel.symbol(isLocal: false))
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro))
                        .foregroundStyle(LocationLabel.color(isLocal: false))
                }
            }
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .fill(selected ? SynoraTokens.Colors.controlFill : Color.clear)
            )
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .id(conversation.id)
        .help("\(model), \(isLocal ? "local only" : "includes cloud messages")")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(conversation.title), \(model), \(isLocal ? "local only" : "includes cloud messages")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { container.openConversation(conversation.id) }
        .accessibilityAction(named: "Rename") { onRename(conversation) }
        .contextMenu {
            Button("Rename…") { onRename(conversation) }
            Button("Duplicate") {
                Task { await container.chatViewModel.duplicateConversation(conversation) }
            }
            Divider()
            Button("Delete", role: .destructive) {
                Task { await container.chatViewModel.deleteConversation(conversation) }
            }
        }
    }
}

// MARK: - Status

private struct SidebarStatusFooter: View {
    @Bindable var container: AppContainer
    @State private var confirmsLeavingLocalOnly = false

    var body: some View {
        VStack(spacing: SynoraTokens.Spacing.xxxs) {
            if container.localOnlyMode {
                localOnlyRow
                    .synoraTransition(.fade)
            }
            HStack(spacing: SynoraTokens.Spacing.xs) {
                runtimeStatus(container.shellStatus)
                if !container.localOnlyMode {
                    SynoraIconButton(systemImage: "lock.shield", label: "Turn on Local-Only Mode") {
                        container.localOnlyMode = true
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.vertical, SynoraTokens.Spacing.xs)
        .overlay(alignment: .top) { Divider() }
        .synoraAnimation(.standard, value: container.localOnlyMode)
        .confirmationDialog("Turn off Local-Only Mode?", isPresented: $confirmsLeavingLocalOnly) {
            Button("Turn Off") { container.localOnlyMode = false }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cloud models and cloud model discovery become available again. Synora still asks before sending a local chat to the cloud.")
        }
    }

    private func runtimeStatus(_ status: ShellStatus) -> some View {
        Button {
            container.selectedDestination = status.memoryPressure == .critical ? .resources : .runtimes
        } label: {
            HStack(spacing: SynoraTokens.Spacing.sm) {
                Circle()
                    .fill(status.tone.color)
                    .frame(width: SynoraTokens.Size.statusDot, height: SynoraTokens.Size.statusDot)
                    .frame(width: SynoraTokens.Spacing.xl)
                VStack(alignment: .leading, spacing: 0) {
                    Text(status.headline)
                        .font(SynoraTokens.Typography.caption.weight(.medium))
                    if !status.detail.isEmpty {
                        Text(status.detail)
                            .font(SynoraTokens.Typography.micro)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SynoraTokens.Spacing.sm)
            .padding(.vertical, SynoraTokens.Spacing.xxs)
            .synoraAnimation(.quick, value: status)
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help("\(status.headline). Models loaded: \(status.loadedModelCount). Click to open \(status.memoryPressure == .critical ? "Resources" : "Runtimes").")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var localOnlyRow: some View {
        Button {
            confirmsLeavingLocalOnly = true
        } label: {
            SynoraRow("Local-Only Mode is on", symbol: "lock.shield.fill", symbolColor: SynoraTokens.Colors.localBadge)
                .foregroundStyle(SynoraTokens.Colors.localBadge)
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help("Nothing is sent to cloud providers. Click to turn off.")
        .accessibilityHint("Turns off Local-Only Mode after asking you to confirm")
    }
}
