#!/usr/bin/env swift
// Regenerates Synora/Resources/AppIcon.icns from assets/synora-logo.svg.
// Run from the repository root after changing the logo: swift scripts/make-app-icon.swift
import AppKit

let source = URL(fileURLWithPath: "assets/synora-logo.svg")
let output = URL(fileURLWithPath: "Synora/Resources/AppIcon.icns")
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("synora-\(UUID().uuidString)")
    .appendingPathComponent("AppIcon.iconset")

guard let logo = NSImage(contentsOf: source) else {
    fatalError("Could not read \(source.path). Run this from the repository root.")
}

// The logo's tile spans 960 of 1024 points. macOS icon tiles span 824 of 1024,
// so the artwork is scaled down to line up with other apps in the Dock.
let scale: CGFloat = 824.0 / 960.0

func render(pixels: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )?.retagging(with: .sRGB), let context = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Could not create a \(pixels) px bitmap")
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let side = CGFloat(pixels) * scale
    let inset = (CGFloat(pixels) - side) / 2
    logo.draw(in: NSRect(x: inset, y: inset, width: side, height: side))
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode a \(pixels) px PNG")
    }
    return png
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset.deletingLastPathComponent()) }

for points in [16, 32, 128, 256, 512] {
    try render(pixels: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(pixels: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["--convert", "icns", "--output", output.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(output.path)")
