import SwiftUI

/// ⌘K: jump to any screen, chat or model (ADR-0051).
struct CommandPaletteView: View {
    let container: AppContainer
    @State private var query = ""
    @State private var selection: PaletteItem.Action?
    @State private var lastPointer: CGPoint?
    @FocusState private var isSearchFocused: Bool

    private var items: [PaletteItem] {
        CommandPaletteIndex.items(
            query: query,
            conversations: container.chatViewModel.conversations,
            models: container.chatViewModel.availableModels,
            recentModelKeys: container.chatViewModel.recentModelKeys,
            localOnlyMode: container.localOnlyMode
        )
    }

    var body: some View {
        let items = items
        VStack(spacing: 0) {
            searchField(items)
            Divider()
            if items.isEmpty {
                Text("Nothing matches “\(query)”.")
                    .font(SynoraTokens.Typography.callout)
                    .foregroundStyle(.secondary)
                    .padding(SynoraTokens.Spacing.xxl)
            } else {
                results(items)
            }
        }
        .frame(width: SynoraTokens.Size.paletteWidth)
        .synoraPanel()
        .onAppear {
            selection = items.first?.id
            isSearchFocused = true
        }
        .onChange(of: query) { selection = self.items.first?.id }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command Palette")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private func close() {
        container.isCommandPaletteVisible = false
    }

    private func move(_ offset: Int, in items: [PaletteItem]) -> KeyPress.Result {
        selection = KeyboardListMove.target(from: selection, in: items.map(\.id), by: offset)
        return .handled
    }

    private func searchField(_ items: [PaletteItem]) -> some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Go to a screen, chat or model", text: $query)
                .textFieldStyle(.plain)
                .font(SynoraTokens.Typography.paletteInput)
                .focused($isSearchFocused)
                .onKeyPress(.downArrow) { move(1, in: items) }
                .onKeyPress(.upArrow) { move(-1, in: items) }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
                .onSubmit {
                    if let selection { container.perform(selection) }
                }
        }
        .padding(.horizontal, SynoraTokens.Spacing.lg)
        .padding(.vertical, SynoraTokens.Spacing.lg)
    }

    private func results(_ items: [PaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: SynoraTokens.Spacing.xxxs) {
                    ForEach(items) { item in
                        row(item)
                    }
                }
                .padding(SynoraTokens.Spacing.sm)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(items.count), 9.5) * (SynoraTokens.Size.paletteRow + SynoraTokens.Spacing.xxxs) + SynoraTokens.Spacing.lg)
            .onChange(of: selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ item: PaletteItem) -> some View {
        let selected = selection == item.id
        return Button {
            container.perform(item.action)
        } label: {
            SynoraRow(
                item.title,
                symbol: item.symbol,
                symbolColor: item.isLocal.map { LocationLabel.color(isLocal: $0) },
                height: SynoraTokens.Size.paletteRow
            ) {
                Text(item.detail)
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .background { if selected { SynoraSelectionHighlight() } }
        }
        .buttonStyle(.plain)
        .id(item.id)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .onContinuousHover(coordinateSpace: .global) { phase in
            // Follow real pointer movement only, not rows that scroll under a still pointer.
            guard case .active(let point) = phase else { return }
            if let lastPointer, lastPointer != point { selection = item.id }
            lastPointer = point
        }
    }
}
