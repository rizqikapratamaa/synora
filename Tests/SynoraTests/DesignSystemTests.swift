import SwiftUI
import Testing
@testable import SynoraCore

@Suite("Design system")
struct DesignSystemTests {
    private typealias RGB = (r: Double, g: Double, b: Double)

    private static let textSwatches: [(name: String, swatch: SynoraSwatch)] = [
        ("accent", SynoraPalette.accent), ("local", SynoraPalette.local), ("cloud", SynoraPalette.cloud),
        ("success", SynoraPalette.success), ("warning", SynoraPalette.warning),
        ("danger", SynoraPalette.danger), ("info", SynoraPalette.info)
    ]
    private static let surfaces = [SynoraPalette.canvas, SynoraPalette.sunken, SynoraPalette.raised]

    private func rgb(_ hex: UInt32) -> RGB {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    private func luminance(_ color: RGB) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private func blend(_ top: RGB, over base: RGB, _ alpha: Double) -> RGB {
        (top.r * alpha + base.r * (1 - alpha), top.g * alpha + base.g * (1 - alpha), top.b * alpha + base.b * (1 - alpha))
    }

    /// Lowest contrast of a text color on every surface, both plain and on its own badge tint.
    private func worstContrast(_ text: SynoraSwatch, _ variant: KeyPath<SynoraSwatch, UInt32>) -> Double {
        let foreground = rgb(text[keyPath: variant])
        return Self.surfaces.flatMap { surface -> [Double] in
            let base = rgb(surface[keyPath: variant])
            return [contrast(foreground, base), contrast(foreground, blend(foreground, over: base, SynoraTokens.Opacity.tint))]
        }.min() ?? 0
    }

    @Test("Text colors meet 4.5:1 on every surface and badge tint in Light and Dark")
    func standardContrast() {
        for (name, swatch) in Self.textSwatches {
            #expect(worstContrast(swatch, \.light) >= 4.5, "\(name) light")
            #expect(worstContrast(swatch, \.dark) >= 4.5, "\(name) dark")
        }
    }

    @Test("Increase Contrast variants are stronger and reach at least 6:1")
    func increasedContrast() {
        for (name, swatch) in Self.textSwatches {
            let light = worstContrast(swatch, \.lightHighContrast)
            let dark = worstContrast(swatch, \.darkHighContrast)
            #expect(light >= 6 && light > worstContrast(swatch, \.light), "\(name) light \(light)")
            #expect(dark >= 6 && dark > worstContrast(swatch, \.dark), "\(name) dark \(dark)")
        }
    }

    @Test("White labels are readable on the primary button fill in every appearance")
    func primaryButtonContrast() {
        let fill = SynoraPalette.accentFill
        for hex in [fill.light, fill.dark, fill.lightHighContrast, fill.darkHighContrast] {
            #expect(contrast((1, 1, 1), rgb(hex)) >= 4.5)
        }
    }

    /// Perceptual distance in OKLab, scaled by 100. Around 2 is barely noticeable.
    private func distance(_ a: UInt32, _ b: UInt32) -> Double {
        func lab(_ hex: UInt32) -> (Double, Double, Double) {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            let color = rgb(hex)
            let (r, g, b) = (linear(color.r), linear(color.g), linear(color.b))
            let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
            let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
            let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
            return (
                0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
            )
        }
        let (x, y) = (lab(a), lab(b))
        return 100 * sqrt(pow(x.0 - y.0, 2) + pow(x.1 - y.1, 2) + pow(x.2 - y.2, 2))
    }

    @Test("Accent, local and cloud stay clearly different from each other")
    func colorSeparation() {
        for variant in [\SynoraSwatch.light, \SynoraSwatch.dark] {
            let accent = SynoraPalette.accent[keyPath: variant]
            let local = SynoraPalette.local[keyPath: variant]
            let cloud = SynoraPalette.cloud[keyPath: variant]
            #expect(distance(accent, cloud) >= 10)
            #expect(distance(accent, local) >= 10)
            #expect(distance(local, cloud) >= 10)
        }
    }

    @Test("Reduce Motion removes movement and keeps only the short fade")
    func reduceMotion() {
        #expect(SynoraMotion.standard.animation(reduceMotion: true) == nil)
        #expect(SynoraMotion.emphasized.animation(reduceMotion: true) == nil)
        #expect(SynoraMotion.quick.animation(reduceMotion: true) == SynoraTokens.Animation.reduced)
        #expect(SynoraMotion.standard.animation(reduceMotion: false) == SynoraTokens.Animation.standard)
        #expect(SynoraMotion.emphasized.animation(reduceMotion: false) == SynoraTokens.Animation.emphasized)
    }

    @MainActor
    @Test("Location wording always names where a message goes")
    func locationLabel() {
        #expect(LocationLabel(isLocal: true, destination: "Ollama").text == "Stays on this Mac")
        #expect(LocationLabel(isLocal: false, destination: "Anthropic").text == "Sends to Anthropic")
        #expect(LocationLabel.symbol(isLocal: true) != LocationLabel.symbol(isLocal: false))
    }
}
