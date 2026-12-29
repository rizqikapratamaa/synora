import AppKit
import SwiftUI

// MARK: - Interaction Feedback

/// Shared hover and press feedback for every Synora control.
private struct InteractiveSurface: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    let isPressed: Bool
    let hoverFill: Color
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(hoverFill)
                    .opacity(isHovering && isEnabled ? 1 : 0)
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(isPressed ? SynoraTokens.Opacity.pressed : 1)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .synoraAnimation(.quick, value: isPressed)
            .synoraAnimation(.quick, value: isHovering)
            .onHover { isHovering = $0 }
    }
}

/// Draws a border only when Increase Contrast is on, where fills alone are not enough.
private struct HighContrastBorder: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.55), lineWidth: SynoraTokens.Size.hairline)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Button Styles

/// The single most important action in a view.
public struct SynoraPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SynoraTokens.Typography.control)
            .padding(.horizontal, SynoraTokens.Spacing.md)
            .frame(minHeight: SynoraTokens.Size.buttonHeight)
            .foregroundStyle(isEnabled ? SynoraTokens.Colors.onAccent : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .fill(isEnabled ? SynoraTokens.Colors.accentFill : SynoraTokens.Colors.controlFill)
            )
            .modifier(InteractiveSurface(isPressed: configuration.isPressed, hoverFill: Color.white.opacity(0.10), radius: SynoraTokens.Radius.control))
            .synoraAnimation(.quick, value: isEnabled)
    }
}

public struct SynoraSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SynoraTokens.Typography.control)
            .padding(.horizontal, SynoraTokens.Spacing.md)
            .frame(minHeight: SynoraTokens.Size.buttonHeight)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .fill(SynoraTokens.Colors.controlFill)
            )
            .modifier(HighContrastBorder(radius: SynoraTokens.Radius.control))
            .modifier(InteractiveSurface(isPressed: configuration.isPressed, hoverFill: SynoraTokens.Colors.hoverFill, radius: SynoraTokens.Radius.control))
            .opacity(isEnabled ? 1 : SynoraTokens.Opacity.disabled)
    }
}

/// Quiet at rest so rows of actions stay calm. Confirmation dialogs carry the real warning.
public struct SynoraDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SynoraTokens.Typography.control)
            .padding(.horizontal, SynoraTokens.Spacing.md)
            .frame(minHeight: SynoraTokens.Size.buttonHeight)
            .foregroundStyle(isEnabled ? SynoraTokens.Colors.danger : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .fill(SynoraTokens.Colors.controlFill)
            )
            .modifier(HighContrastBorder(radius: SynoraTokens.Radius.control))
            .modifier(InteractiveSurface(isPressed: configuration.isPressed, hoverFill: SynoraTokens.Colors.danger.opacity(SynoraTokens.Opacity.tint), radius: SynoraTokens.Radius.control))
            .opacity(isEnabled ? 1 : SynoraTokens.Opacity.disabled)
    }
}

/// Chrome-free style for rows, toolbar items and inline actions. Shows a fill on hover.
public struct SynoraGhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let radius: CGFloat

    public init(radius: CGFloat = SynoraTokens.Radius.control) {
        self.radius = radius
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(InteractiveSurface(isPressed: configuration.isPressed, hoverFill: SynoraTokens.Colors.hoverFill, radius: radius))
            .opacity(isEnabled ? 1 : SynoraTokens.Opacity.disabled)
    }
}

public struct SynoraIconButton: View {
    let systemImage: String
    let label: String
    let role: ButtonRole?
    let isCompact: Bool
    let action: () -> Void

    public init(systemImage: String, label: String, role: ButtonRole? = nil, isCompact: Bool = false, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.role = role
        self.isCompact = isCompact
        self.action = action
    }

    public var body: some View {
        let side = isCompact ? SynoraTokens.Size.compactButtonHeight : SynoraTokens.Size.iconButton
        Button(role: role, action: action) {
            Image(systemName: systemImage)
                .font(SynoraTokens.Typography.icon(isCompact ? SynoraTokens.Size.iconSmall : SynoraTokens.Size.iconMedium))
                .synoraSymbolTransition()
                .frame(width: side, height: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Copies text and confirms it with a checkmark for a moment.
public struct SynoraCopyButton: View {
    let label: String
    let text: () -> String
    @State private var copied = false

    public init(label: String = "Copy", text: @escaping () -> String) {
        self.label = label
        self.text = text
    }

    public var body: some View {
        SynoraIconButton(systemImage: copied ? "checkmark" : "doc.on.doc", label: copied ? "Copied" : label, isCompact: true) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(), forType: .string)
            copied = true
        }
        .synoraAnimation(.quick, value: copied)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// One round button that turns from Send into Stop. Keeps its identity so the change can animate.
public struct SynoraSendButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let isGenerating: Bool
    let action: () -> Void

    public init(isGenerating: Bool, action: @escaping () -> Void) {
        self.isGenerating = isGenerating
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                .font(SynoraTokens.Typography.icon(isGenerating ? SynoraTokens.Size.iconSmall : SynoraTokens.Size.iconMedium, weight: .semibold))
                .synoraSymbolTransition()
                .foregroundStyle(isGenerating ? SynoraTokens.Colors.windowBackground : (isEnabled ? SynoraTokens.Colors.onAccent : Color.secondary))
                .frame(width: SynoraTokens.Size.buttonHeight, height: SynoraTokens.Size.buttonHeight)
                .background(Circle().fill(isGenerating ? Color.primary : (isEnabled ? SynoraTokens.Colors.accentFill : SynoraTokens.Colors.controlFill)))
        }
        .buttonStyle(SynoraGhostButtonStyle(radius: SynoraTokens.Size.buttonHeight / 2))
        .synoraAnimation(.emphasized, value: isGenerating)
        .synoraAnimation(.quick, value: isEnabled)
        .help(isGenerating ? "Stop (Esc)" : "Send (⌘↩)")
        .accessibilityLabel(isGenerating ? "Stop reply" : "Send message")
    }
}

/// Multi-line editor that grows with its text up to a limit, then scrolls.
public struct SynoraGrowingTextEditor: View {
    @Binding var text: String
    let prompt: String
    let maxHeight: CGFloat

    public init(text: Binding<String>, prompt: String, maxHeight: CGFloat = SynoraTokens.Size.composerTextMaxHeight) {
        self._text = text
        self.prompt = prompt
        self.maxHeight = maxHeight
    }

    public var body: some View {
        // A hidden copy sets the height. A few thousand characters always reach the limit,
        // so a long paste never costs more than that to measure.
        Text(text.prefix(4_000) + " ")
            .font(SynoraTokens.Typography.reading)
            // Matches the inset NSTextView puts around its lines.
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(0)
            .accessibilityHidden(true)
            // Fixed after the limit, so the frame hugs the text instead of filling up to the limit.
            .frame(maxHeight: maxHeight, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .clipped()
            .overlay {
                TextEditor(text: $text)
                    .font(SynoraTokens.Typography.reading)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.automatic)
                    .accessibilityLabel(prompt)
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .font(SynoraTokens.Typography.reading)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// One quiet line about something that needs attention, with an optional control on the right.
public struct SynoraNotice<Trailing: View>: View {
    let text: String
    let symbol: String
    let tone: StatusTone
    let trailing: Trailing

    public init(_ text: String, symbol: String, tone: StatusTone, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SynoraTokens.Spacing.xs) {
            Image(systemName: symbol)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            // Not `fixedSize`: at the narrowest measured width that would make the whole window too tall.
            Text(text)
            Spacer(minLength: SynoraTokens.Spacing.sm)
            trailing
        }
        .font(SynoraTokens.Typography.caption)
        .accessibilityElement(children: .contain)
        .synoraTransition(.fade)
    }
}

// MARK: - Status & Provenance Badges

public enum StatusTone: Sendable {
    case positive
    case warning
    case critical
    case info
    case neutral

    public var color: Color {
        switch self {
        case .positive: SynoraTokens.Colors.success
        case .warning: SynoraTokens.Colors.warning
        case .critical: SynoraTokens.Colors.danger
        case .info: SynoraTokens.Colors.info
        case .neutral: .secondary
        }
    }
}

public struct StatusBadge: View {
    let text: String
    let tone: StatusTone
    let symbol: String?

    public init(_ text: String, tone: StatusTone, symbol: String? = nil) {
        self.text = text
        self.tone = tone
        self.symbol = symbol
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xxs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro, weight: .semibold))
                    .synoraSymbolTransition()
            } else {
                Circle()
                    .fill(tone.color)
                    .frame(width: SynoraTokens.Size.statusDot, height: SynoraTokens.Size.statusDot)
            }
            Text(text)
                .font(SynoraTokens.Typography.caption.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .padding(.vertical, SynoraTokens.Spacing.xxxs)
        .foregroundStyle(tone.color)
        .background(Capsule().fill(tone.color.opacity(SynoraTokens.Opacity.tint)))
        .synoraAnimation(.quick, value: text)
        .accessibilityElement(children: .combine)
    }
}

public struct CapabilityBadge: View {
    let text: String
    let symbol: String?
    let tint: Color

    public init(_ text: String, symbol: String? = nil, tint: Color = .secondary) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xxs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro))
            }
            Text(text)
                .font(SynoraTokens.Typography.micro.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, SynoraTokens.Spacing.xs)
        .padding(.vertical, SynoraTokens.Spacing.xxxs)
        .foregroundStyle(tint)
        .background(Capsule().fill(SynoraTokens.Colors.controlFill))
        .accessibilityElement(children: .combine)
    }
}

/// States where a number comes from. Neutral on purpose: provenance is a fact, not a status.
public struct ProvenanceTag: View {
    let provenance: MetadataProvenance

    public init(_ provenance: MetadataProvenance) {
        self.provenance = provenance
    }

    private var explanation: String {
        switch provenance {
        case .measured: "Measured by Synora on this Mac"
        case .verified: "Verified by Synora"
        case .providerReported: "Reported by the model provider"
        case .runtimeReported: "Reported by the local runtime"
        case .estimated: "Estimated, not measured"
        case .userConfigured: "Set by you"
        case .unavailable: "Not available"
        }
    }

    public var body: some View {
        CapabilityBadge(provenance.label)
            .help(explanation)
            .accessibilityLabel("Source: \(provenance.label)")
            .accessibilityHint(explanation)
    }
}

/// Where a model runs, always as symbol, words and color together.
public struct LocationLabel: View {
    let isLocal: Bool
    let text: String

    public init(isLocal: Bool, text: String) {
        self.isLocal = isLocal
        self.text = text
    }

    /// Phrase used beside a selected model, for example in the composer.
    public init(isLocal: Bool, destination: String) {
        self.init(isLocal: isLocal, text: isLocal ? "Stays on this Mac" : "Sends to \(destination)")
    }

    nonisolated public static func symbol(isLocal: Bool) -> String { isLocal ? "laptopcomputer" : "cloud.fill" }

    public static func color(isLocal: Bool) -> Color {
        isLocal ? SynoraTokens.Colors.localBadge : SynoraTokens.Colors.cloudBadge
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            Image(systemName: Self.symbol(isLocal: isLocal))
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                .synoraSymbolTransition()
            Text(text)
                .font(SynoraTokens.Typography.callout)
                .lineLimit(1)
        }
        .foregroundStyle(Self.color(isLocal: isLocal))
        .synoraAnimation(.standard, value: isLocal)
        .accessibilityElement(children: .combine)
    }
}

/// Label of a quiet button that opens a list or settings: an optional symbol, the current choice, and arrows.
public struct SynoraChoiceLabel: View {
    let text: String
    let symbol: String?
    let tint: Color

    public init(_ text: String, symbol: String? = nil, tint: Color = .secondary) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    /// A choice that decides whether data stays on this Mac.
    public init(_ text: String, isLocal: Bool) {
        self.init(text, symbol: LocationLabel.symbol(isLocal: isLocal), tint: LocationLabel.color(isLocal: isLocal))
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                    .foregroundStyle(tint)
                    .synoraSymbolTransition()
            }
            Text(text)
                .contentTransition(.opacity)
            Image(systemName: "chevron.up.chevron.down")
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .font(SynoraTokens.Typography.control)
        .lineLimit(1)
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .frame(height: SynoraTokens.Size.iconButton)
        .contentShape(Rectangle())
        .synoraAnimation(.standard, value: text)
    }
}

// MARK: - Rows

/// One selectable line in the sidebar or the Command Palette.
public struct SynoraRow<Trailing: View>: View {
    let title: String
    let symbol: String?
    let symbolColor: Color?
    let isSelected: Bool
    let isFocused: Bool
    let height: CGFloat
    let trailing: Trailing

    public init(
        _ title: String,
        symbol: String? = nil,
        symbolColor: Color? = nil,
        isSelected: Bool = false,
        isFocused: Bool = false,
        height: CGFloat = SynoraTokens.Size.row,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.symbol = symbol
        self.symbolColor = symbolColor
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.height = height
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            if let symbol {
                Image(systemName: symbol)
                    .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconRow))
                    .foregroundStyle(symbolColor ?? (isSelected ? SynoraTokens.Colors.accent : Color.secondary))
                    .frame(width: SynoraTokens.Spacing.xl)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(SynoraTokens.Typography.callout.weight(isSelected ? .medium : .regular))
                .lineLimit(1)
            Spacer(minLength: SynoraTokens.Spacing.xxs)
            trailing
        }
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .frame(height: height)
        .contentShape(Rectangle())
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .strokeBorder(SynoraTokens.Colors.accent, lineWidth: SynoraTokens.Size.focusRing)
            }
        }
    }
}

/// Selection highlight. Give rows in one list the same namespace to make it slide between them.
public struct SynoraSelectionHighlight: View {
    public init() {}

    public var body: some View {
        RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
            .fill(SynoraTokens.Colors.selectionFill)
    }
}

/// Search field for lists.
public struct SynoraSearchField: View {
    @Binding var text: String
    @FocusState private var ownFocus: Bool
    let prompt: String
    let focus: FocusState<Bool>.Binding?

    /// Pass `focus` to move keyboard focus here from the parent view.
    public init(_ prompt: String, text: Binding<String>, focus: FocusState<Bool>.Binding? = nil) {
        self.prompt = prompt
        self._text = text
        self.focus = focus
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(SynoraTokens.Typography.callout)
                .focused(focus ?? $ownFocus)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, SynoraTokens.Spacing.sm)
        .frame(height: SynoraTokens.Size.row)
        .background(
            RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                .fill(SynoraTokens.Colors.controlFill)
        )
    }
}

// MARK: - Activity

/// Shown only while a reply is being generated. Stops when the window is not visible.
public struct StreamingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.synoraWindowIsVisible) private var windowIsVisible
    let label: String
    let isAnimated: Bool

    /// Pass `isAnimated: false` when something else already moves, such as text being written.
    public init(_ label: String, isAnimated: Bool = true) {
        self.label = label
        self.isAnimated = isAnimated
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            Image(systemName: "ellipsis")
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconLarge, weight: .bold))
                .foregroundStyle(SynoraTokens.Colors.accent)
                .symbolEffect(.variableColor.iterative, options: .repeating, isActive: isAnimated && !reduceMotion && windowIsVisible)
            Text(label)
                .font(SynoraTokens.Typography.callout)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
        }
        .synoraAnimation(.quick, value: label)
        .accessibilityElement(children: .combine)
    }
}

/// Placeholder for content that is really loading. Never use it for unavailable data.
public struct SkeletonBlock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.synoraWindowIsVisible) private var windowIsVisible
    let width: CGFloat?
    let height: CGFloat

    public init(width: CGFloat? = nil, height: CGFloat = SynoraTokens.Spacing.md) {
        self.width = width
        self.height = height
    }

    public var body: some View {
        Group {
            if reduceMotion || !windowIsVisible {
                block
            } else {
                block.phaseAnimator([1.0, 0.45]) { view, opacity in
                    view.opacity(opacity)
                } animation: { _ in
                    .easeInOut(duration: 0.8)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var block: some View {
        RoundedRectangle(cornerRadius: SynoraTokens.Radius.badge, style: .continuous)
            .fill(SynoraTokens.Colors.controlFill)
            .frame(width: width, height: height)
    }
}

// MARK: - Containers & Cards

public struct SurfaceCard<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(SynoraTokens.Spacing.lg)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.card, style: .continuous)
                    .fill(SynoraTokens.Colors.surface)
            )
            .modifier(HighContrastBorder(radius: SynoraTokens.Radius.card))
    }
}

/// Depth for the few things that float. Everything else separates with fill and space.
public enum SynoraElevation: Sendable {
    /// Sits just above the page, such as the composer.
    case floating
    /// Covers the page, such as the Command Palette.
    case overlay
}

extension View {
    public func synoraElevation(_ elevation: SynoraElevation) -> some View {
        switch elevation {
        case .floating: shadow(color: .black.opacity(0.10), radius: 14, y: 5)
        case .overlay: shadow(color: .black.opacity(0.25), radius: 32, y: 14)
        }
    }

    /// Translucent overlay panel. Opaque when Reduce Transparency is on.
    public func synoraPanel(radius: CGFloat = SynoraTokens.Radius.panel) -> some View {
        modifier(SynoraPanelModifier(radius: radius))
    }
}

extension View {
    /// The floating card that holds a screen's main input. Its border marks keyboard focus.
    public func synoraComposerSurface(isFocused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: SynoraTokens.Radius.panel, style: .continuous)
        return padding(SynoraTokens.Spacing.md)
            .background(shape.fill(SynoraTokens.Colors.elevatedSurface).synoraElevation(.floating))
            .overlay(
                shape
                    .strokeBorder(isFocused ? SynoraTokens.Colors.accent.opacity(0.5) : SynoraTokens.Colors.border, lineWidth: SynoraTokens.Size.hairline)
                    .allowsHitTesting(false)
            )
            .synoraAnimation(.quick, value: isFocused)
    }

    /// Outlines a page while a file is held over it, and says what can be dropped.
    public func synoraDropHint(_ text: String, isVisible: Bool) -> some View {
        overlay {
            if isVisible {
                let shape = RoundedRectangle(cornerRadius: SynoraTokens.Radius.panel, style: .continuous)
                shape
                    .fill(SynoraTokens.Colors.windowBackground.opacity(0.9))
                    .overlay(shape.strokeBorder(SynoraTokens.Colors.accent, lineWidth: SynoraTokens.Size.focusRing))
                    .overlay {
                        Label(text, systemImage: "square.and.arrow.down")
                            .font(SynoraTokens.Typography.sectionTitle)
                            .foregroundStyle(SynoraTokens.Colors.accent)
                    }
                    .padding(SynoraTokens.Spacing.md)
                    .allowsHitTesting(false)
                    .synoraTransition(.fade)
            }
        }
        .synoraAnimation(.quick, value: isVisible)
    }
}

private struct SynoraPanelModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(reduceTransparency ? AnyShapeStyle(SynoraTokens.Colors.elevatedSurface) : AnyShapeStyle(.regularMaterial), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(SynoraTokens.Colors.border, lineWidth: SynoraTokens.Size.hairline).allowsHitTesting(false))
            .modifier(HighContrastBorder(radius: radius))
            .synoraElevation(.overlay)
    }
}

public struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String?
    let symbol: String
    let tone: StatusTone
    let provenance: MetadataProvenance?

    public init(
        title: String,
        value: String,
        subtitle: String? = nil,
        symbol: String,
        tone: StatusTone = .neutral,
        provenance: MetadataProvenance? = nil
    ) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.symbol = symbol
        self.tone = tone
        self.provenance = provenance
    }

    public var body: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                HStack {
                    Label(title, systemImage: symbol)
                        .font(SynoraTokens.Typography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let provenance {
                        ProvenanceTag(provenance)
                    }
                }
                Text(value)
                    .font(SynoraTokens.Typography.metricValue)
                    .foregroundStyle(tone == .neutral ? Color.primary : tone.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .synoraAnimation(.standard, value: value)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SynoraTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

public struct SectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    public init(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                Text(title)
                    .font(SynoraTokens.Typography.sectionTitle)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SynoraTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
    }
}

public struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?

    public init(
        symbol: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: SynoraTokens.Spacing.md) {
            Image(systemName: symbol)
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconHero, weight: .light))
                .foregroundStyle(SynoraTokens.Colors.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(SynoraTokens.Typography.sectionTitle)
            Text(message)
                .font(SynoraTokens.Typography.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SynoraPrimaryButtonStyle())
                    .padding(.top, SynoraTokens.Spacing.xxs)
            }
        }
        .padding(SynoraTokens.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct ErrorBanner: View {
    let title: String
    let message: String
    let onDismiss: (() -> Void)?
    let onRetry: (() -> Void)?

    public init(
        title: String = "Error",
        message: String,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.onRetry = onRetry
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(alignment: .top, spacing: SynoraTokens.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SynoraTokens.Colors.danger)
                .padding(.top, SynoraTokens.Spacing.xxxs)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xxxs) {
                Text(title)
                    .font(SynoraTokens.Typography.cardTitle)
                Text(message)
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            if let onRetry {
                Button("Retry", action: onRetry)
                    .buttonStyle(SynoraSecondaryButtonStyle())
            }
            if let onDismiss {
                SynoraIconButton(systemImage: "xmark", label: "Dismiss", action: onDismiss)
            }
        }
        .padding(SynoraTokens.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: SynoraTokens.Radius.card, style: .continuous)
                .fill(SynoraTokens.Colors.danger.opacity(SynoraTokens.Opacity.tint))
        )
        .modifier(HighContrastBorder(radius: SynoraTokens.Radius.card))
        .accessibilityElement(children: .contain)
        .synoraTransition(.rise)
    }
}
