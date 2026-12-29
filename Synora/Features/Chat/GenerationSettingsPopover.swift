import SwiftUI

/// Preset, system prompt and sampling for the open chat.
struct GenerationSettingsPopover: View {
    @Bindable var viewModel: ChatViewModel

    private var settings: Binding<GenerationSettings> { $viewModel.activeConversation.generationSettings }

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.lg) {
            row("Preset") {
                Menu(settings.wrappedValue.presetName) {
                    ForEach(GenerationPreset.builtIn) { preset in
                        Button(preset.name) { viewModel.applyPreset(preset) }
                    }
                }
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                Text("System prompt")
                SynoraGrowingTextEditor(text: settings.systemPrompt, prompt: "How should the model behave?", maxHeight: SynoraTokens.Size.thumbnailHeight)
                    .padding(SynoraTokens.Spacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                            .fill(SynoraTokens.Colors.controlFill)
                    )
            }

            VStack(spacing: SynoraTokens.Spacing.xs) {
                row("Temperature") {
                    Text(String(format: "%.2f", settings.wrappedValue.temperature ?? 0.7))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { settings.wrappedValue.temperature ?? 0.7 },
                    // Rounded here, not with `step`, which would draw 40 tick marks.
                    set: { settings.wrappedValue.temperature = ($0 / 0.05).rounded() * 0.05 }
                ), in: 0...2)
                .accessibilityLabel("Temperature")
            }

            row("Context length") {
                Picker("Context length", selection: Binding(
                    get: { settings.wrappedValue.contextLength ?? 4096 },
                    set: { settings.wrappedValue.contextLength = $0 }
                )) {
                    ForEach([2048, 4096, 8192, 16384, 32768], id: \.self) { Text($0.formatted()).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }

            if viewModel.selectedModelDescriptor?.capabilities.supportsReasoning == true {
                row("Thinking") {
                    Picker("Thinking", selection: thinkingSelection) {
                        Text("Default").tag(0)
                        Text("On").tag(1)
                        Text("Off").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
        .font(SynoraTokens.Typography.callout)
        .padding(SynoraTokens.Spacing.lg)
        .frame(width: SynoraTokens.Size.popoverWidth)
    }

    private var thinkingSelection: Binding<Int> {
        Binding(
            get: {
                switch settings.wrappedValue.thinkingMode {
                case .providerDefault: 0
                case .enabled, .level: 1
                case .disabled: 2
                }
            },
            set: { index in
                settings.wrappedValue.thinkingMode = switch index {
                case 1: .enabled
                case 2: .disabled
                default: .providerDefault
                }
            }
        )
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            control()
        }
    }
}
