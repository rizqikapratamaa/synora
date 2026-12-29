import SwiftUI

/// Searchable list of local and cloud models, usable entirely from the keyboard.
public struct ModelSelectorPopover: View {
    @Bindable var viewModel: ChatViewModel
    let selectedID: ModelID?
    let localOnlyMode: Bool
    @Binding var isPresented: Bool
    let onChoose: (ModelDescriptor) -> Void
    let onOpenModels: () -> Void

    @State private var query = ""
    @State private var location: ModelLocationFilter = .all
    @State private var reasoningOnly = false
    @State private var highlighted: ModelID?
    @State private var lastPointer: CGPoint?
    @FocusState private var isSearchFocused: Bool

    /// `viewModel` supplies the catalog, favorites and recents. `onChoose` decides what a choice changes.
    public init(
        viewModel: ChatViewModel,
        selectedID: ModelID?,
        localOnlyMode: Bool,
        isPresented: Binding<Bool>,
        onChoose: @escaping (ModelDescriptor) -> Void,
        onOpenModels: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.selectedID = selectedID
        self.onChoose = onChoose
        self.localOnlyMode = localOnlyMode
        self._isPresented = isPresented
        self.onOpenModels = onOpenModels
    }

    private var sections: [ModelPickerSection] {
        ModelPickerIndex.sections(
            models: viewModel.availableModels,
            query: query,
            location: location,
            reasoningOnly: reasoningOnly,
            localOnlyMode: localOnlyMode,
            favorites: viewModel.favoriteModelKeys,
            recents: viewModel.recentModelKeys
        )
    }

    public var body: some View {
        let sections = sections
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SynoraSearchField("Search models", text: $query, focus: $isSearchFocused)
                    .onKeyPress(.downArrow) { move(1, in: sections) }
                    .onKeyPress(.upArrow) { move(-1, in: sections) }
                    .onSubmit { chooseHighlighted(in: sections) }
                HStack {
                    if localOnlyMode {
                        Label("Local-Only Mode hides cloud models", systemImage: "lock.shield.fill")
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(SynoraTokens.Colors.localBadge)
                    } else {
                        Picker("Location", selection: $location) {
                            ForEach(ModelLocationFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    Spacer()
                    Toggle("Reasoning", isOn: $reasoningOnly)
                        .toggleStyle(.checkbox)
                        .font(SynoraTokens.Typography.caption)
                }
            }
            .padding(SynoraTokens.Spacing.md)
            Divider()
            if sections.isEmpty {
                EmptyStateView(
                    symbol: "cube.box",
                    title: viewModel.availableModels.isEmpty ? "No models yet" : "No matching models",
                    message: "Install a local model, or connect a cloud provider in Providers.",
                    actionTitle: "Open Models",
                    action: {
                        isPresented = false
                        onOpenModels()
                    }
                )
                .fixedSize(horizontal: false, vertical: true)
            } else {
                list(sections)
            }
        }
        .frame(width: SynoraTokens.Size.modelPickerWidth)
        .onAppear {
            highlighted = selectedID
            isSearchFocused = true
        }
        .onChange(of: sections) { _, sections in
            let ids = sections.flatMap(\.models).map(\.id)
            if highlighted.map(ids.contains) != true { highlighted = ids.first }
        }
    }

    private func list(_ sections: [ModelPickerSection]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                    ForEach(sections) { section in
                        Text(section.title)
                            .font(SynoraTokens.Typography.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, SynoraTokens.Spacing.sm)
                            .padding(.top, SynoraTokens.Spacing.sm)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.models) { model in
                            ModelPickerRow(
                                model: model,
                                isSelected: selectedID == model.id,
                                isHighlighted: highlighted == model.id,
                                isFavorite: viewModel.favoriteModelKeys.contains(model.id.canonicalKey),
                                isDefault: viewModel.defaultModelKey == model.id.canonicalKey,
                                onChoose: { choose(model) },
                                onToggleFavorite: { viewModel.toggleFavorite(model.id) },
                                onMakeDefault: { viewModel.setDefaultModel(model.id) }
                            )
                            .id(model.id)
                            .onContinuousHover(coordinateSpace: .global) { phase in
                                guard case .active(let point) = phase else { return }
                                if let lastPointer, lastPointer != point { highlighted = model.id }
                                lastPointer = point
                            }
                        }
                    }
                }
                .padding(.horizontal, SynoraTokens.Spacing.sm)
                .padding(.bottom, SynoraTokens.Spacing.sm)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: SynoraTokens.Size.modelPickerHeight)
            .fixedSize(horizontal: false, vertical: true)
            .onChange(of: highlighted) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func move(_ offset: Int, in sections: [ModelPickerSection]) -> KeyPress.Result {
        highlighted = KeyboardListMove.target(from: highlighted, in: sections.flatMap(\.models).map(\.id), by: offset)
        return .handled
    }

    private func chooseHighlighted(in sections: [ModelPickerSection]) {
        if let model = sections.flatMap(\.models).first(where: { $0.id == highlighted }) { choose(model) }
    }

    private func choose(_ model: ModelDescriptor) {
        isPresented = false
        onChoose(model)
    }
}

private struct ModelPickerRow: View {
    let model: ModelDescriptor
    let isSelected: Bool
    let isHighlighted: Bool
    let isFavorite: Bool
    let isDefault: Bool
    let onChoose: () -> Void
    let onToggleFavorite: () -> Void
    let onMakeDefault: () -> Void

    var body: some View {
        let isLocal = model.executionLocation == .local
        HStack(spacing: SynoraTokens.Spacing.xxs) {
            Button(action: onChoose) {
                HStack(spacing: SynoraTokens.Spacing.sm) {
                    Image(systemName: LocationLabel.symbol(isLocal: isLocal))
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconRow))
                        .foregroundStyle(LocationLabel.color(isLocal: isLocal))
                        .frame(width: SynoraTokens.Spacing.xl)
                    VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                        HStack(spacing: SynoraTokens.Spacing.xs) {
                            Text(model.displayName)
                                .font(SynoraTokens.Typography.callout.weight(.medium))
                            if model.installStatus == .loaded { StatusBadge("Loaded", tone: .positive) }
                            if isDefault { CapabilityBadge("Default") }
                        }
                        Text(detail)
                            .font(SynoraTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                        ModalityBadgesRow(capabilities: model.capabilities)
                    }
                    .lineLimit(1)
                    Spacer(minLength: SynoraTokens.Spacing.xs)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall, weight: .semibold))
                            .foregroundStyle(SynoraTokens.Colors.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)

            HStack(spacing: 0) {
                SynoraIconButton(systemImage: isFavorite ? "star.fill" : "star", label: isFavorite ? "Remove from favorites" : "Add to favorites", isCompact: true, action: onToggleFavorite)
                    .foregroundStyle(isFavorite ? SynoraTokens.Colors.accent : Color.secondary)
                    .opacity(isFavorite || isHighlighted ? 1 : 0)
                SynoraIconButton(systemImage: isDefault ? "pin.fill" : "pin", label: isDefault ? "Default model" : "Make default", isCompact: true, action: onMakeDefault)
                    .foregroundStyle(isDefault ? SynoraTokens.Colors.accent : Color.secondary)
                    .opacity(isDefault || isHighlighted ? 1 : 0)
            }
        }
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .padding(.vertical, SynoraTokens.Spacing.xs)
        .background { if isHighlighted { SynoraSelectionHighlight() } }
    }

    private var detail: String {
        [
            model.providerName,
            model.installStatus == .loaded || model.installStatus == .installed || model.installStatus == .cloudAvailable ? nil : model.installStatus.label,
            model.parameterSize,
            model.contextCapacity.map { "\($0 / ($0.isMultiple(of: 1024) ? 1024 : 1000))K context" },
            model.executionLocation == .local ? model.estimatedMemoryBytes.map { "about \(SynoraFormatter.bytes($0)) memory" } : nil,
            model.pricing.map { "\(SynoraFormatter.usd($0.inputPerMillionUSD)) per 1M input tokens" }
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
