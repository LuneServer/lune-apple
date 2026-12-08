#!/usr/bin/env swift

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Brand Color Palette (lune-brand/BRAND.md & tokens.json)

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

private func srgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(colorSpace: sRGB, components: [r, g, b, alpha])!
}

private enum Palette {
    static let bgStart = srgb(0x1C1C20)
    static let bgMid = srgb(0x111114)
    static let bgEnd = srgb(0x09090B)
    static let obsidian = srgb(0x09090B)
    static let lunarWhite = srgb(0xFFFFFF)
    static let lunarMid = srgb(0xE5E5EA)
    static let lunarEnd = srgb(0x9A9AA3)
    static let inkPrimary = srgb(0xF5F5F7)
    static let inkSecondary = srgb(0xA1A1A6)
}

// MARK: - Bitmap Helpers

private func makeContext(width: Int, height: Int, opaque: Bool) -> CGContext {
    let bitmapInfo: UInt32 = opaque
        ? CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: sRGB,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext \(width)x\(height)")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to SVG top-left origin coordinate system (y-down)
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    return ctx
}

private func writePNG(from ctx: CGContext, to url: URL, opaque: Bool) throws {
    guard let image = ctx.makeImage() else {
        fatalError("Failed to make CGImage for \(url.path)")
    }
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        fatalError("Failed to create PNG destination at \(url.path)")
    }

    let props: [CFString: Any] = opaque
        ? [kCGImagePropertyHasAlpha: false]
        : [kCGImagePropertyHasAlpha: true]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Failed to write PNG at \(url.path)")
    }
}

// MARK: - Horizon Mark Geometry (Exact lune-mark.svg 64x64 coordinates)

/// Builds the rising Lunar Silver semi-circle moon path in 64x64 SVG coordinates:
/// `M 13.11 33.5 A 19 19 0 1 1 50.89 33.5 Z`
/// Exact circle center: (32.0, 31.458456), radius: 19.0
/// Chord y = 33.5 -> dy = +2.041544, dx = ±18.89 -> angles 173.8318° to 6.1682° clockwise (y-down).
private func makeMoonPath() -> CGPath {
    let cx: CGFloat = 32.0
    let r: CGFloat = 19.0
    let chordY: CGFloat = 33.5
    let dx: CGFloat = 18.89
    let dy = sqrt(r * r - dx * dx) // ~2.0415435
    let cy = chordY - dy           // ~31.4584565

    let startAngle = atan2(chordY - cy, 13.11 - cx) // ~3.0339 rad (173.83°)
    let endAngle = atan2(chordY - cy, 50.89 - cx)   // ~0.1077 rad (6.17°)

    let path = CGMutablePath()
    // In a y-down flipped context, CoreGraphics `clockwise: false` sweeps in increasing angle
    // (173.83° -> 270° top -> 360° -> 6.17°), matching SVG sweep-flag=1, large-arc-flag=1.
    path.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: startAngle, endAngle: endAngle, clockwise: false)
    path.closeSubpath()
    return path
}

private func makeHorizonGradient() -> CGGradient {
    CGGradient(
        colorsSpace: sRGB,
        colors: [Palette.lunarWhite, Palette.lunarMid, Palette.lunarEnd] as CFArray,
        locations: [0.0, 0.65, 1.0]
    )!
}

/// Draws the moon in 64x64 local coordinates with the exact vertical Lunar Silver gradient.
private func drawMoon(in ctx: CGContext) {
    let moonPath = makeMoonPath()
    let bounds = moonPath.boundingBox
    let gradient = makeHorizonGradient()

    ctx.saveGState()
    ctx.addPath(moonPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: bounds.midX, y: bounds.minY),
        end: CGPoint(x: bounds.midX, y: bounds.maxY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()
}

/// Draws the 3 tapering Horizon reflection bars in 64x64 local coordinates.
private func drawReflectionBars(in ctx: CGContext) {
    let bars: [(rect: CGRect, radius: CGFloat, opacity: CGFloat)] = [
        (CGRect(x: 10, y: 37.5, width: 44, height: 3.2), 1.6, 0.90),
        (CGRect(x: 17, y: 43.7, width: 30, height: 2.8), 1.4, 0.55),
        (CGRect(x: 24, y: 49.5, width: 16, height: 2.4), 1.2, 0.28),
    ]
    let gradient = makeHorizonGradient()

    for bar in bars {
        let rounded = CGPath(
            roundedRect: bar.rect,
            cornerWidth: bar.radius,
            cornerHeight: bar.radius,
            transform: nil
        )
        ctx.saveGState()
        ctx.setAlpha(bar.opacity)
        ctx.addPath(rounded)
        ctx.clip()
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: bar.rect.midX, y: bar.rect.minY),
            end: CGPoint(x: bar.rect.midX, y: bar.rect.maxY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        ctx.restoreGState()
    }
}

private func drawDiagonalObsidianBackground(in ctx: CGContext, width: CGFloat, height: CGFloat) {
    let bgGradient = CGGradient(
        colorsSpace: sRGB,
        colors: [Palette.bgStart, Palette.bgMid, Palette.bgEnd] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: width, y: height),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
}

private func drawRadialLunarGlow(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    peakOpacity: CGFloat = 0.12
) {
    let glowGradient = CGGradient(
        colorsSpace: sRGB,
        colors: [
            srgb(0xFFFFFF, alpha: peakOpacity),
            srgb(0xA1A1A6, alpha: peakOpacity * 0.27),
            srgb(0x09090B, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.60, 1.0]
    )!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

// MARK: - App Icon Layers

/// Computes centered transform for the 64x64 Horizon mark inside an app icon canvas.
/// Mark actual height is ~39.44 of 64 units (~61.6%). Sizing the 64x64 box to 0.78 * height
/// renders the mark at ~48% of canvas height, leaving >50% clearspace vertically (>= 25% rule)
/// and keeping it comfortably inside the tvOS parallax safe zone.
private func applyIconMarkTransform(in ctx: CGContext, width: CGFloat, height: CGFloat) {
    let boxSize = height * 0.78
    let scale = boxSize / 64.0
    // Mark visual center in 64x64 is (32.0, 32.18)
    let originX = (width - boxSize) / 2.0
    let originY = (height - boxSize) / 2.0 - (0.18 * scale)
    ctx.translateBy(x: originX, y: originY)
    ctx.scaleBy(x: scale, y: scale)
}

private func generateIconBack(width: Int, height: Int, to url: URL) throws {
    let ctx = makeContext(width: width, height: height, opaque: true)
    drawDiagonalObsidianBackground(in: ctx, width: CGFloat(width), height: CGFloat(height))
    try writePNG(from: ctx, to: url, opaque: true)
}

private func generateIconMiddle(width: Int, height: Int, to url: URL) throws {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let ctx = makeContext(width: width, height: height, opaque: false)

    drawRadialLunarGlow(
        in: ctx,
        center: CGPoint(x: w * 0.50, y: h * 0.38),
        radius: h * 0.68,
        peakOpacity: 0.12
    )

    ctx.saveGState()
    applyIconMarkTransform(in: ctx, width: w, height: h)
    drawReflectionBars(in: ctx)
    ctx.restoreGState()

    try writePNG(from: ctx, to: url, opaque: false)
}

private func generateIconFront(width: Int, height: Int, to url: URL) throws {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let ctx = makeContext(width: width, height: height, opaque: false)

    ctx.saveGState()
    applyIconMarkTransform(in: ctx, width: w, height: h)
    drawMoon(in: ctx)
    ctx.restoreGState()

    try writePNG(from: ctx, to: url, opaque: false)
}

// MARK: - iOS / iPadOS App Icon

/// Flattened, opaque 1024 × 1024 iPhone / iPad icon built from the same three layers as the tvOS
/// parallax stack (Obsidian back, lunar glow + Horizon reflection bars, rising moon). The 64 × 64
/// mark box is 0.66 of the side so the mark keeps >= 25% clearspace inside the system squircle.
private func generateIOSIcon(side: Int, to url: URL) throws {
    let s = CGFloat(side)
    let ctx = makeContext(width: side, height: side, opaque: true)
    drawDiagonalObsidianBackground(in: ctx, width: s, height: s)
    drawRadialLunarGlow(
        in: ctx,
        center: CGPoint(x: s * 0.50, y: s * 0.40),
        radius: s * 0.62,
        peakOpacity: 0.12
    )

    let boxSize = s * 0.66
    let scale = boxSize / 64.0
    ctx.saveGState()
    ctx.translateBy(x: (s - boxSize) / 2.0, y: (s - boxSize) / 2.0 - (0.18 * scale))
    ctx.scaleBy(x: scale, y: scale)
    drawReflectionBars(in: ctx)
    drawMoon(in: ctx)
    ctx.restoreGState()

    try writePNG(from: ctx, to: url, opaque: true)
}

// MARK: - Top Shelf Banners

private func drawTextLine(
    _ text: String,
    fontSize: CGFloat,
    weight: NSFont.Weight,
    tracking: CGFloat,
    color: CGColor,
    in ctx: CGContext,
    origin: CGPoint
) -> CGSize {
    let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .kern: tracking,
    ]
    let attrString = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attrString)

    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

    ctx.saveGState()
    // CoreText expects standard bottom-up y coordinates
    ctx.textMatrix = .identity
    ctx.translateBy(x: origin.x, y: origin.y + ascent)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()

    return CGSize(width: width, height: ascent + descent)
}

private func measureTextLine(
    _ text: String,
    fontSize: CGFloat,
    weight: NSFont.Weight,
    tracking: CGFloat
) -> (width: CGFloat, ascent: CGFloat, descent: CGFloat) {
    let font = NSFont.systemFont(ofSize: fontSize, weight: weight)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .kern: tracking,
    ]
    let attrString = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attrString)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    return (width, ascent, descent)
}

private func generateTopShelf(width: Int, height: Int, to url: URL) throws {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let ctx = makeContext(width: width, height: height, opaque: true)

    // Deep Obsidian #09090B canvas
    ctx.setFillColor(Palette.obsidian)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

    // Subtle radial lunar atmosphere glow centered behind the lockup
    drawRadialLunarGlow(
        in: ctx,
        center: CGPoint(x: w * 0.50, y: h * 0.42),
        radius: h * 0.85,
        peakOpacity: 0.10
    )

    // Scale relative to 720pt base height
    let s = h / 720.0

    // Horizontal lockup matching lune-lockup-dark.svg proportions:
    // Mark box: 148pt, gap: 28pt, "Lune" wordmark: 108pt Semibold (-0.025em tracking)
    let markBoxSize: CGFloat = 152.0 * s
    let markScale = markBoxSize / 64.0
    let gap: CGFloat = 24.0 * s
    let wordmarkFontSize: CGFloat = 112.0 * s
    let wordmarkTracking: CGFloat = wordmarkFontSize * -0.025

    let wordMetrics = measureTextLine("Lune", fontSize: wordmarkFontSize, weight: .semibold, tracking: wordmarkTracking)
    // Visual width of mark in 64x64 is 44 units (x: 10..54)
    let markVisualWidth = 44.0 * markScale
    let lockupTotalWidth = markVisualWidth + gap + wordMetrics.width
    let lockupStartX = (w - lockupTotalWidth) / 2.0

    // Vertical positioning: center lockup + tagline nicely in canvas
    let lockupCenterY = h * 0.44
    let markOriginX = lockupStartX - (10.0 * markScale)
    let markOriginY = lockupCenterY - (32.18 * markScale)

    ctx.saveGState()
    ctx.translateBy(x: markOriginX, y: markOriginY)
    ctx.scaleBy(x: markScale, y: markScale)
    drawMoon(in: ctx)
    drawReflectionBars(in: ctx)
    ctx.restoreGState()

    let wordX = lockupStartX + markVisualWidth + gap
    // Vertically center cap-height of "Lune" with mark center
    let capHeightApprox = wordMetrics.ascent * 0.72
    let wordTopY = lockupCenterY - (wordMetrics.ascent - capHeightApprox / 2.0) - (capHeightApprox * 0.04)
    _ = drawTextLine(
        "Lune",
        fontSize: wordmarkFontSize,
        weight: .semibold,
        tracking: wordmarkTracking,
        color: Palette.inkPrimary,
        in: ctx,
        origin: CGPoint(x: wordX, y: wordTopY)
    )

    // Tagline below lockup in Silver Muted (#A1A1A6)
    let tagline = "Your universe. Your media."
    let taglineFontSize: CGFloat = 34.0 * s
    let taglineTracking: CGFloat = 0.4 * s
    let tagMetrics = measureTextLine(tagline, fontSize: taglineFontSize, weight: .regular, tracking: taglineTracking)
    let tagX = (w - tagMetrics.width) / 2.0
    let tagTopY = lockupCenterY + (markBoxSize * 0.46) + (28.0 * s)

    _ = drawTextLine(
        tagline,
        fontSize: taglineFontSize,
        weight: .regular,
        tracking: taglineTracking,
        color: Palette.inkSecondary,
        in: ctx,
        origin: CGPoint(x: tagX, y: tagTopY)
    )

    try writePNG(from: ctx, to: url, opaque: true)
}

// MARK: - Contents.json Writers

private func writeJSON(_ object: Any, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let data = try JSONSerialization.data(
        withJSONObject: object,
        options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: url, options: .atomic)
}

private let xcodeInfo: [String: Any] = ["author": "xcode", "version": 1]

private func writeImageStack(
    at stackURL: URL,
    specs: [(scale: String, width: Int, height: Int, suffix: String)]
) throws {
    let layers = ["Front", "Middle", "Back"]
    try writeJSON(
        [
            "info": xcodeInfo,
            "layers": layers.map { ["filename": "\($0).imagestacklayer"] },
        ],
        to: stackURL.appendingPathComponent("Contents.json")
    )

    for layer in layers {
        let layerURL = stackURL.appendingPathComponent("\(layer).imagestacklayer")
        try writeJSON(["info": xcodeInfo], to: layerURL.appendingPathComponent("Contents.json"))

        let contentSetURL = layerURL.appendingPathComponent("Content.imageset")
        var imagesJSON: [[String: Any]] = []

        for spec in specs {
            let filename = "\(layer.lowercased())\(spec.suffix).png"
            let fileURL = contentSetURL.appendingPathComponent(filename)
            switch layer {
            case "Back":
                try generateIconBack(width: spec.width, height: spec.height, to: fileURL)
            case "Middle":
                try generateIconMiddle(width: spec.width, height: spec.height, to: fileURL)
            case "Front":
                try generateIconFront(width: spec.width, height: spec.height, to: fileURL)
            default:
                break
            }
            imagesJSON.append([
                "filename": filename,
                "idiom": "tv",
                "scale": spec.scale,
            ])
        }

        try writeJSON(
            [
                "images": imagesJSON,
                "info": xcodeInfo,
            ],
            to: contentSetURL.appendingPathComponent("Contents.json")
        )
    }
}

private func writeTopShelfImageSet(
    at setURL: URL,
    baseName: String,
    width1x: Int,
    height1x: Int
) throws {
    let file1x = "\(baseName).png"
    let file2x = "\(baseName)@2x.png"

    try generateTopShelf(width: width1x, height: height1x, to: setURL.appendingPathComponent(file1x))
    try generateTopShelf(width: width1x * 2, height: height1x * 2, to: setURL.appendingPathComponent(file2x))

    try writeJSON(
        [
            "images": [
                ["filename": file1x, "idiom": "tv", "scale": "1x"],
                ["filename": file2x, "idiom": "tv", "scale": "2x"],
            ],
            "info": xcodeInfo,
        ],
        to: setURL.appendingPathComponent("Contents.json")
    )
}

// MARK: - Main Entrypoint

private func run() throws {
    let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
    let xcassetsURL = repoRoot
        .appendingPathComponent("Apps")
        .appendingPathComponent("LuneTV")
        .appendingPathComponent("Resources")
        .appendingPathComponent("Assets.xcassets")
    let brandAssetsURL = xcassetsURL.appendingPathComponent("AppIcon.brandassets")

    // Root Assets.xcassets/Contents.json
    try writeJSON(["info": xcodeInfo], to: xcassetsURL.appendingPathComponent("Contents.json"))

    // AppIcon.brandassets/Contents.json
    try writeJSON(
        [
            "assets": [
                [
                    "filename": "App Icon.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "400x240",
                ],
                [
                    "filename": "App Icon - App Store.imagestack",
                    "idiom": "tv",
                    "role": "primary-app-icon",
                    "size": "1280x768",
                ],
                [
                    "filename": "Top Shelf Image.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image",
                    "size": "1920x720",
                ],
                [
                    "filename": "Top Shelf Image Wide.imageset",
                    "idiom": "tv",
                    "role": "top-shelf-image-wide",
                    "size": "2320x720",
                ],
            ],
            "info": xcodeInfo,
        ],
        to: brandAssetsURL.appendingPathComponent("Contents.json")
    )

    // 1. Home Screen Parallax App Icon (400x240 @1x, 800x480 @2x)
    try writeImageStack(
        at: brandAssetsURL.appendingPathComponent("App Icon.imagestack"),
        specs: [
            (scale: "1x", width: 400, height: 240, suffix: ""),
            (scale: "2x", width: 800, height: 480, suffix: "@2x"),
        ]
    )

    // 2. App Store Parallax App Icon (1280x768 @1x)
    try writeImageStack(
        at: brandAssetsURL.appendingPathComponent("App Icon - App Store.imagestack"),
        specs: [
            (scale: "1x", width: 1280, height: 768, suffix: "-appstore"),
        ]
    )

    // 3. Top Shelf Standard (1920x720 @1x, 3840x1440 @2x)
    try writeTopShelfImageSet(
        at: brandAssetsURL.appendingPathComponent("Top Shelf Image.imageset"),
        baseName: "top-shelf",
        width1x: 1920,
        height1x: 720
    )

    // 4. Top Shelf Wide (2320x720 @1x, 4640x1440 @2x)
    try writeTopShelfImageSet(
        at: brandAssetsURL.appendingPathComponent("Top Shelf Image Wide.imageset"),
        baseName: "top-shelf-wide",
        width1x: 2320,
        height1x: 720
    )

    print("Generated tvOS brand assets in \(brandAssetsURL.path)")

    // 5. iPhone / iPad app icon (single 1024 × 1024 universal image)
    let iosIconSetURL = repoRoot
        .appendingPathComponent("Apps")
        .appendingPathComponent("LuneiOS")
        .appendingPathComponent("Resources")
        .appendingPathComponent("Assets.xcassets")
        .appendingPathComponent("AppIcon.appiconset")
    try FileManager.default.createDirectory(at: iosIconSetURL, withIntermediateDirectories: true)
    try generateIOSIcon(side: 1024, to: iosIconSetURL.appendingPathComponent("AppIcon-1024.png"))
    try writeJSON(
        [
            "images": [
                [
                    "filename": "AppIcon-1024.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                ],
            ],
            "info": xcodeInfo,
        ],
        to: iosIconSetURL.appendingPathComponent("Contents.json")
    )
    print("Generated iOS app icon in \(iosIconSetURL.path)")
}

do {
    try run()
} catch {
    fputs("Error: \(error)\n", stderr)
    exit(1)
}
