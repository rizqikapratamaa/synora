import AppKit
import SwiftUI

/// One color with explicit values for Light, Dark and their Increase Contrast variants.
/// Kept as plain hex so contrast can be verified in unit tests.
public struct SynoraSwatch: Sendable, Hashable {
    public let light: UInt32
    public let dark: UInt32
    public let lightHighContrast: UInt32
    public let darkHighContrast: UInt32

    public init(light: UInt32, dark: UInt32, lightHighContrast: UInt32? = nil, darkHighContrast: UInt32? = nil) {
        self.light = light
        self.dark = dark
        self.lightHighContrast = lightHighContrast ?? light
        self.darkHighContrast = darkHighContrast ?? dark
    }

    public var color: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua
            ])
            switch match {
            case .darkAqua: return Self.nsColor(dark)
            case .accessibilityHighContrastAqua: return Self.nsColor(lightHighContrast)
            case .accessibilityHighContrastDarkAqua: return Self.nsColor(darkHighContrast)
            default: return Self.nsColor(light)
            }
        })
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Raw palette (ADR-0051). Views use `SynoraTokens.Colors`, never these values directly.
public enum SynoraPalette {
    // Surfaces, back to front
    public static let canvas = SynoraSwatch(light: 0xFFFFFF, dark: 0x1D1C1F)
    public static let sunken = SynoraSwatch(light: 0xF5F4F6, dark: 0x252428)
    public static let raised = SynoraSwatch(light: 0xFFFFFF, dark: 0x2A282D)

    // Identity, taken from the violet in assets/synora-logo.svg. `accent` is for text, icons and tints; `accentFill` sits behind white labels.
    public static let accent = SynoraSwatch(light: 0x6B3FD4, dark: 0xC3B1FF, lightHighContrast: 0x4A2BA8, darkHighContrast: 0xDCD0FF)
    public static let accentFill = SynoraSwatch(light: 0x6B3FD4, dark: 0x7357DB, lightHighContrast: 0x4A2BA8, darkHighContrast: 0x5A3CC0)

    // Where inference runs. Always paired with a symbol and words, never color alone.
    public static let local = SynoraSwatch(light: 0x0B6E69, dark: 0x5CCFC4, lightHighContrast: 0x07504C, darkHighContrast: 0x8FE8DF)
    public static let cloud = SynoraSwatch(light: 0x0B66A8, dark: 0x62B8F0, lightHighContrast: 0x084B7E, darkHighContrast: 0xA9DAFB)

    // Status
    public static let success = SynoraSwatch(light: 0x2A6E35, dark: 0x86D694, lightHighContrast: 0x1B5025, darkHighContrast: 0xAEE9B8)
    public static let warning = SynoraSwatch(light: 0x8A4500, dark: 0xFFB35C, lightHighContrast: 0x673300, darkHighContrast: 0xFFCD94)
    public static let danger = SynoraSwatch(light: 0xB82828, dark: 0xFF8A80, lightHighContrast: 0x8E1616, darkHighContrast: 0xFFB4AD)
    /// Neutral slate, so blue keeps one meaning: cloud.
    public static let info = SynoraSwatch(light: 0x4A5878, dark: 0xAEBBD3, lightHighContrast: 0x333F5A, darkHighContrast: 0xCDD7E8)
}

/// Centralized Synora Design System tokens (ADR-0020, ADR-0051).
/// All views MUST reference these tokens rather than hardcoded visual literals.
public enum SynoraTokens {
    public enum Spacing {
        public static let xxxs: CGFloat = 2
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 6
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 24
        public static let xxxl: CGFloat = 32
    }

    public enum Radius {
        public static let badge: CGFloat = 6
        public static let control: CGFloat = 8
        public static let card: CGFloat = 14
        public static let bubble: CGFloat = 16
        public static let panel: CGFloat = 20
    }

    public enum Size {
        public static let buttonHeight: CGFloat = 30
        public static let compactButtonHeight: CGFloat = 24
        public static let iconButton: CGFloat = 28
        public static let iconMicro: CGFloat = 10
        public static let iconSmall: CGFloat = 12
        public static let iconRow: CGFloat = 13
        public static let iconMedium: CGFloat = 15
        public static let iconLarge: CGFloat = 20
        public static let iconHero: CGFloat = 34
        public static let statusDot: CGFloat = 7
        public static let hairline: CGFloat = 1
        public static let focusRing: CGFloat = 2
        public static let row: CGFloat = 28
        public static let paletteRow: CGFloat = 36
        public static let paletteWidth: CGFloat = 580
        /// Text area of the composer before it starts to scroll.
        public static let composerTextMaxHeight: CGFloat = 180
        public static let bubbleMaxWidth: CGFloat = 540
        public static let thumbnailWidth: CGFloat = 180
        public static let thumbnailHeight: CGFloat = 120
        public static let popoverWidth: CGFloat = 340
        public static let modelPickerWidth: CGFloat = 440
        public static let modelPickerHeight: CGFloat = 380
        public static let sheetWidth: CGFloat = 480
        public static let inspectorWidth: CGFloat = 280
        /// Voice orb, alone on the page and above a conversation.
        public static let orb: CGFloat = 208
        public static let orbCompact: CGFloat = 136
        public static let slider: CGFloat = 110
        public static let timestampColumn: CGFloat = 76
        /// Comfortable reading measure for message text.
        public static let readingWidth: CGFloat = 720
    }

    public enum Colors {
        public static let windowBackground = SynoraPalette.canvas.color
        public static let surface = SynoraPalette.sunken.color
        public static let elevatedSurface = SynoraPalette.raised.color
        public static let border = Color(nsColor: .separatorColor)
        /// Quiet fill that works on top of any surface.
        public static let subtleFill = Color.primary.opacity(0.05)
        public static let controlFill = Color.primary.opacity(0.07)
        public static let hoverFill = Color.primary.opacity(0.06)

        public static let accent = SynoraPalette.accent.color
        public static let accentFill = SynoraPalette.accentFill.color
        public static let onAccent = Color.white
        public static let selectionFill = SynoraPalette.accent.color.opacity(0.15)

        public static let success = SynoraPalette.success.color
        public static let warning = SynoraPalette.warning.color
        public static let danger = SynoraPalette.danger.color
        public static let info = SynoraPalette.info.color
        public static let localBadge = SynoraPalette.local.color
        public static let cloudBadge = SynoraPalette.cloud.color

        public static let syntaxKeyword = SynoraPalette.accent.color
        public static let syntaxString = SynoraPalette.info.color
    }

    public enum Opacity {
        /// Badge background behind text of the same tint.
        public static let tint: Double = 0.10
        public static let pressed: Double = 0.78
        public static let disabled: Double = 0.45
    }

    public enum Typography {
        public static let display = Font.largeTitle.weight(.semibold)
        public static let pageTitle = Font.title2.weight(.semibold)
        public static let sectionTitle = Font.headline
        public static let cardTitle = Font.subheadline.weight(.semibold)
        public static let body = Font.body
        /// Long-form message text.
        public static let reading = Font.system(size: 14)
        public static let callout = Font.callout
        public static let paletteInput = Font.title3
        public static let control = Font.callout.weight(.medium)
        public static let caption = Font.caption
        public static let micro = Font.caption2
        public static let code = Font.system(.callout, design: .monospaced)
        public static let metricValue = Font.title3.weight(.semibold).monospacedDigit()

        /// The only way to size an SF Symbol explicitly.
        public static func icon(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight)
        }
    }

    /// Curves only. Apply them through `synoraAnimation`, `withSynoraAnimation` or
    /// `synoraTransition` in `SynoraMotion.swift`, which honor Reduce Motion.
    public enum Animation {
        public static let quick = SwiftUI.Animation.easeOut(duration: 0.15)
        public static let standard = SwiftUI.Animation.spring(response: 0.30, dampingFraction: 0.86)
        public static let emphasized = SwiftUI.Animation.spring(response: 0.38, dampingFraction: 0.80)
        /// The gap between two microphone readings, so the voice ring moves without stepping.
        public static let meterDuration = 0.1
        /// Used for fades when Reduce Motion is on. Movement is not animated at all.
        public static let reduced = SwiftUI.Animation.easeOut(duration: 0.15)
    }
}
