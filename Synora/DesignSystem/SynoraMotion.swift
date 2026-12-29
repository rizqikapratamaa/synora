import AppKit
import SwiftUI

/// Semantic motion roles (ADR-0051). Motion explains a state change and never delays input.
public enum SynoraMotion: Sendable, CaseIterable {
    /// Hover, press and small fades.
    case quick
    /// Navigation, messages, popovers, panels and disclosure.
    case standard
    /// A control changing identity, such as Send becoming Stop.
    case emphasized

    /// With Reduce Motion, movement roles return nil so positions and sizes change instantly.
    /// Fades still run, because `SynoraTransition` carries its own animation in that case.
    public func animation(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else {
            return self == .quick ? SynoraTokens.Animation.reduced : nil
        }
        return switch self {
        case .quick: SynoraTokens.Animation.quick
        case .standard: SynoraTokens.Animation.standard
        case .emphasized: SynoraTokens.Animation.emphasized
        }
    }
}

/// `withAnimation` that honors the system Reduce Motion setting.
@MainActor
public func withSynoraAnimation<Result>(
    _ motion: SynoraMotion = .standard,
    _ body: () throws -> Result
) rethrows -> Result {
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    return try withAnimation(motion.animation(reduceMotion: reduceMotion), body)
}

/// Named transitions. Each one becomes a plain fade when Reduce Motion is on.
public enum SynoraTransition: Sendable {
    case fade
    /// New content settling into place from slightly below.
    case rise
    /// Palettes and popovers growing from their top edge.
    case overlay
    case slide(Edge)

    public func transition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity.animation(SynoraTokens.Animation.reduced) }
        return switch self {
        case .fade: .opacity
        case .rise: .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity)
        case .overlay: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
        case .slide(let edge): .opacity.combined(with: .move(edge: edge))
        }
    }
}

// MARK: - Environment

private struct WindowVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while the hosting window is fully covered, minimized or hidden.
    /// Repeating animations must stop when this is false.
    public var synoraWindowIsVisible: Bool {
        get { self[WindowVisibleKey.self] }
        set { self[WindowVisibleKey.self] = newValue }
    }
}

extension View {
    /// Apply once at the root of each window: brand tint plus window visibility for looping effects.
    public func synoraEnvironment() -> some View {
        modifier(SynoraEnvironmentModifier())
    }

    public func synoraAnimation<Value: Equatable>(_ motion: SynoraMotion, value: Value) -> some View {
        modifier(SynoraAnimationModifier(motion: motion, value: value))
    }

    public func synoraTransition(_ transition: SynoraTransition) -> some View {
        modifier(SynoraTransitionModifier(transition: transition))
    }

    /// Animates one SF Symbol turning into another. Swaps instantly with Reduce Motion.
    public func synoraSymbolTransition() -> some View {
        modifier(SynoraSymbolTransitionModifier())
    }
}

private struct SynoraAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let motion: SynoraMotion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.animation(reduceMotion: reduceMotion), value: value)
    }
}

private struct SynoraTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let transition: SynoraTransition

    func body(content: Content) -> some View {
        content.transition(transition.transition(reduceMotion: reduceMotion))
    }
}

private struct SynoraSymbolTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
    }
}

private struct SynoraEnvironmentModifier: ViewModifier {
    @State private var isVisible = true

    func body(content: Content) -> some View {
        content
            .environment(\.synoraWindowIsVisible, isVisible)
            .tint(SynoraTokens.Colors.accent)
            .background(WindowVisibilityReader(isVisible: $isVisible).accessibilityHidden(true))
    }
}

/// Event-driven window occlusion tracking. Does no work between visibility changes.
private struct WindowVisibilityReader: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onChange = { isVisible = $0 }
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onChange = { isVisible = $0 }
    }

    final class TrackingView: NSView {
        var onChange: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(occlusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: window
            )
            // Read the starting state too: a window that opens covered posts no change.
            // Deferred because this runs inside a SwiftUI view update.
            Task { @MainActor [weak self] in self?.occlusionChanged() }
        }

        @objc private func occlusionChanged() {
            guard let window else { return }
            onChange?(window.occlusionState.contains(.visible))
        }
    }
}
