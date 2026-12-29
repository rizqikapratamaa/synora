import AppKit
import SwiftUI

/// Centralized multimodal UI primitives extending Synora's Design System (Section 23 & ADR-0020).
public struct MicrophoneControlButton: View {
    let isRecording: Bool
    let isBusy: Bool
    let label: String
    let action: () -> Void

    public init(isRecording: Bool, isBusy: Bool = false, label: String = "Voice Dictation", action: @escaping () -> Void) {
        self.isRecording = isRecording
        self.isBusy = isBusy
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isRecording ? "stop.circle.fill" : "mic.fill")
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMedium))
                        .synoraSymbolTransition()
                        .foregroundStyle(isRecording ? SynoraTokens.Colors.danger : Color.primary)
                }
            }
            .frame(width: SynoraTokens.Size.iconButton, height: SynoraTokens.Size.iconButton)
            .background(
                RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                    .fill(isRecording ? SynoraTokens.Colors.danger.opacity(SynoraTokens.Opacity.tint) : Color.clear)
            )
        }
        .buttonStyle(SynoraGhostButtonStyle())
        .synoraAnimation(.quick, value: isRecording)
        .help(isRecording ? "Stop Recording" : label)
        .accessibilityLabel(isRecording ? "Stop Recording" : label)
    }
}

/// Lightweight, low-overhead audio level bar visualizer (no heavy continuous GPU animations).
public struct AudioLevelMeterView: View {
    let level: Float
    let barCount: Int

    public init(level: Float, barCount: Int = 12) {
        self.level = min(1.0, max(0.0, level))
        self.barCount = max(4, barCount)
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xxxs) {
            ForEach(0..<barCount, id: \.self) { index in
                let threshold = Float(index + 1) / Float(barCount)
                let active = level >= threshold * 0.75
                Capsule()
                    .fill(active ? (threshold > 0.8 ? SynoraTokens.Colors.danger : SynoraTokens.Colors.accent) : SynoraTokens.Colors.border.opacity(0.5))
                    .frame(width: SynoraTokens.Spacing.xxs, height: CGFloat(6 + (index % 3) * 4))
            }
        }
        // No animation: readings arrive ten times a second, and smoothing them would redraw without a pause.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audio input level \(Int(level * 100)) percent")
    }
}

/// Persistent visible recording indicator required whenever the microphone is active (ADR-0028).
public struct RecordingIndicatorBadge: View {
    let durationSeconds: Double
    let level: Float
    let onCancel: (() -> Void)?

    public init(durationSeconds: Double, level: Float, onCancel: (() -> Void)? = nil) {
        self.durationSeconds = durationSeconds
        self.level = level
        self.onCancel = onCancel
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.sm) {
            Circle()
                .fill(SynoraTokens.Colors.danger)
                .frame(width: SynoraTokens.Size.statusDot, height: SynoraTokens.Size.statusDot)
            Text("REC \(SynoraFormatter.clock(durationSeconds))")
                .font(SynoraTokens.Typography.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(SynoraTokens.Colors.danger)
            AudioLevelMeterView(level: level, barCount: 10)
            if let onCancel {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.borderless)
                    .font(SynoraTokens.Typography.micro)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, SynoraTokens.Spacing.md)
        .padding(.vertical, SynoraTokens.Spacing.xxs)
        .background(Capsule().fill(SynoraTokens.Colors.danger.opacity(SynoraTokens.Opacity.tint)))
    }
}

/// Consistent modality badges across Model Selector, Models catalog, and Chat header (Section 23).
public struct ModalityBadgesRow: View {
    let capabilities: ModelCapabilities

    public init(capabilities: ModelCapabilities) {
        self.capabilities = capabilities
    }

    public var body: some View {
        HStack(spacing: SynoraTokens.Spacing.xxs) {
            if capabilities.inputModalities.contains(.vision) {
                CapabilityBadge("Vision", symbol: "eye")
            }
            if capabilities.inputModalities.contains(.audio) || capabilities.inputModalities.contains(.audioInput) {
                CapabilityBadge("Audio In", symbol: "waveform")
            }
            if capabilities.outputModalities.contains(.audio) || capabilities.outputModalities.contains(.audioOutput) {
                CapabilityBadge("Audio Out", symbol: "speaker.wave.2")
            }
            if capabilities.supportsReasoning {
                CapabilityBadge("Reasoning", symbol: "brain")
            }
            if capabilities.supportsToolCalling {
                CapabilityBadge("Tools", symbol: "wrench")
            }
        }
    }
}

public struct VoiceSessionStateBadge: View {
    let state: VoiceSessionState

    public init(state: VoiceSessionState) {
        self.state = state
    }

    private var tone: StatusTone {
        switch state {
        case .recording: .critical
        case .listening, .transcribing, .preparingInference, .generating, .speaking: .info
        case .completed: .positive
        case .interrupted, .requestingPermission: .warning
        case .failed: .critical
        case .idle: .neutral
        }
    }

    public var body: some View {
        StatusBadge(state.label, tone: tone, symbol: state.isMicrophoneActive ? "mic.fill" : "waveform")
    }
}

// MARK: - Voice orb

/// Round voice control ringed by bars. The ring only shows real information: microphone levels,
/// the position in a spoken reply, or a sweep while work with no measurable progress is running.
public struct VoiceOrb: View {
    public enum Ring: Equatable, Sendable {
        case rest
        /// Recent microphone levels from 0 to 1, newest first.
        case levels([Double])
        case working
        case progress(Double)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.synoraWindowIsVisible) private var windowIsVisible
    let symbol: String
    let ring: Ring
    let isProminent: Bool
    let size: CGFloat

    /// Levels that travel from the top of the ring to the bottom, down both sides.
    nonisolated public static let levelCount = VoiceRing.barCount / 2 + 1

    public init(symbol: String, ring: Ring, isProminent: Bool, size: CGFloat = SynoraTokens.Size.orb) {
        self.symbol = symbol
        self.ring = ring
        self.isProminent = isProminent
        self.size = size
    }

    public var body: some View {
        ZStack {
            VoiceRing(lengths: VoiceRing.rest)
                .stroke(SynoraTokens.Colors.border, style: StrokeStyle(lineWidth: VoiceRing.barWidth, lineCap: .round))
            if ring == .working {
                ActivityRing(isAnimated: !reduceMotion && windowIsVisible)
                    .synoraTransition(.fade)
            }
            LevelRing(
                lengths: VoiceRing.lengths(for: ring, reduceMotion: reduceMotion),
                isAnimated: !reduceMotion && windowIsVisible
            )
            Circle()
                .fill(isProminent ? SynoraTokens.Colors.accentFill : SynoraTokens.Colors.selectionFill)
                .padding(size * VoiceRing.coreInset)
            Image(systemName: symbol)
                .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconHero * size / SynoraTokens.Size.orb, weight: .medium))
                .synoraSymbolTransition()
                .foregroundStyle(isProminent ? SynoraTokens.Colors.onAccent : SynoraTokens.Colors.accent)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .synoraAnimation(.emphasized, value: isProminent)
        .synoraAnimation(.quick, value: symbol)
    }
}

/// Bars around a circle, each with a length from 0 (hidden) to 1.
struct VoiceRing: Shape {
    static let barCount = 60
    static let barWidth: CGFloat = 3
    static let coreInset = 0.20
    static let restLength = 0.10
    static let rest = Array(repeating: restLength, count: barCount)
    static let hiddenLength = 0.001
    private static let spokenLength = 0.42

    let lengths: [Double]

    static func lengths(for ring: VoiceOrb.Ring, reduceMotion: Bool) -> [Double] {
        switch ring {
        case .rest, .working:
            return Array(repeating: 0, count: barCount)
        case .levels(let levels):
            return (0..<barCount).map { bar in
                // With Reduce Motion nothing travels: the whole ring shows the current level.
                let age = reduceMotion ? 0 : min(bar, barCount - bar)
                let level = levels.indices.contains(age) ? min(1, max(0, levels[age])) : 0
                return restLength + level * (1 - restLength)
            }
        case .progress(let progress):
            let filled = min(1, max(0, progress)) * Double(barCount)
            return (0..<barCount).map { spokenLength * min(1, max(0, filled - Double($0))) }
        }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let inner = radius * (1 - Self.coreInset * 2 + 0.10)
        let reach = radius - inner - Self.barWidth / 2
        var path = Path()
        for (index, length) in lengths.enumerated() where length > Self.hiddenLength {
            let angle = Double(index) / Double(Self.barCount) * 2 * .pi - .pi / 2
            let direction = CGPoint(x: cos(angle), y: sin(angle))
            let end = inner + reach * min(1, length)
            path.move(to: CGPoint(x: rect.midX + direction.x * inner, y: rect.midY + direction.y * inner))
            path.addLine(to: CGPoint(x: rect.midX + direction.x * end, y: rect.midY + direction.y * end))
        }
        return path
    }
}

/// The colored bars. SwiftUI would redraw them on every display frame to glide between readings,
/// so Core Animation does it outside the app's main thread.
private struct LevelRing: NSViewRepresentable {
    let lengths: [Double]
    let isAnimated: Bool

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.show(lengths, isAnimated: isAnimated) }

    final class BarsView: NSView {
        private let bars = CAShapeLayer()
        private var lengths: [Double] = []

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            bars.lineWidth = VoiceRing.barWidth
            bars.lineCap = .round
            bars.fillColor = nil
            layer?.addSublayer(bars)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        /// Same downward-pointing coordinates as the SwiftUI ring behind it.
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ new: [Double], isAnimated: Bool) {
            guard new != lengths else { return }
            // Paths blend only when both have the same bars.
            let blends = isAnimated && window != nil && Self.visibleBars(new) == Self.visibleBars(lengths)
            let old = bars.presentation()?.path ?? bars.path
            lengths = new
            updatePath()
            guard blends else { return bars.removeAnimation(forKey: "level") }
            let glide = CABasicAnimation(keyPath: "path")
            glide.fromValue = old
            glide.duration = SynoraTokens.Animation.meterDuration
            glide.timingFunction = CAMediaTimingFunction(name: .linear)
            bars.add(glide, forKey: "level")
        }

        override func layout() {
            super.layout()
            updatePath()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateColor()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColor()
        }

        private static func visibleBars(_ lengths: [Double]) -> [Bool] { lengths.map { $0 > VoiceRing.hiddenLength } }

        private func updatePath() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bars.frame = bounds
            bars.path = VoiceRing(lengths: lengths).path(in: bounds).cgPath
            CATransaction.commit()
        }

        private func updateColor() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                bars.strokeColor = NSColor(SynoraTokens.Colors.accent).cgColor
            }
        }
    }
}

/// A sweep around the ring while something is running. Core Animation draws it outside the app's
/// main thread, so it costs far less than a repeating SwiftUI animation.
private struct ActivityRing: NSViewRepresentable {
    let isAnimated: Bool

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.isAnimated = isAnimated }

    final class RingView: NSView {
        private let replicator = CAReplicatorLayer()
        private let bar = CALayer()
        private static let period = 1.5

        var isAnimated = false {
            didSet { if oldValue != isAnimated { updateAnimation() } }
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            replicator.instanceCount = VoiceRing.barCount
            replicator.instanceDelay = Self.period / Double(VoiceRing.barCount)
            // Clockwise from the top, in the layer's upward-pointing coordinates.
            replicator.instanceTransform = CATransform3DMakeRotation(-2 * .pi / CGFloat(VoiceRing.barCount), 0, 0, 1)
            bar.cornerRadius = VoiceRing.barWidth / 2
            bar.opacity = 0.35
            replicator.addSublayer(bar)
            layer?.addSublayer(replicator)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            replicator.frame = bounds
            let radius = min(bounds.width, bounds.height) / 2
            let inner = radius * (1 - VoiceRing.coreInset * 2 + 0.10)
            let length = (radius - inner) * 0.6
            bar.frame = CGRect(x: bounds.midX - VoiceRing.barWidth / 2, y: bounds.midY + inner, width: VoiceRing.barWidth, height: length)
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateColor()
            updateAnimation()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColor()
        }

        private func updateColor() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                bar.backgroundColor = NSColor(SynoraTokens.Colors.accent).cgColor
            }
        }

        private func updateAnimation() {
            bar.removeAnimation(forKey: "sweep")
            guard isAnimated, window != nil else { return }
            let sweep = CABasicAnimation(keyPath: "opacity")
            sweep.fromValue = 1
            sweep.toValue = 0
            sweep.duration = Self.period
            sweep.repeatCount = .infinity
            sweep.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bar.add(sweep, forKey: "sweep")
        }
    }
}
