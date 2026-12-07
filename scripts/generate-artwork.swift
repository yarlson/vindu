#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates crisp vector-rendered macOS AppIcon assets (`packaging/Assets.xcassets`)
/// and Retina styled DMG backgrounds (`packaging/dmg/bg.png` + `bg@2x.png`) using
/// only built-in macOS CoreGraphics/AppKit frameworks.

let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let appIconSetURL = rootURL.appendingPathComponent("packaging/Assets.xcassets/AppIcon.appiconset")
let dmgDirURL = rootURL.appendingPathComponent("packaging/dmg")

try FileManager.default.createDirectory(at: appIconSetURL, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: dmgDirURL, withIntermediateDirectories: true)

func savePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "GenerateArtwork", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "GenerateArtwork", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG"])
    }
}

func makeContext(width: Int, height: Int) -> CGContext {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func renderAppIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let ctx = makeContext(width: size, height: size)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // Inset matching macOS icon grid proportions (~10% margin around squircle).
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle elevation shadow for larger sizes.
    ctx.saveGState()
    if size >= 64 {
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018),
                      blur: s * 0.045,
                      color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
    }
    ctx.addPath(cardPath)
    ctx.setFillColor(CGColor(srgbRed: 0.07, green: 0.09, blue: 0.14, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Rich midnight gradient background clipped to squircle.
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let bgColors = [
        CGColor(srgbRed: 0.05, green: 0.07, blue: 0.13, alpha: 1.0),
        CGColor(srgbRed: 0.09, green: 0.14, blue: 0.22, alpha: 1.0),
        CGColor(srgbRed: 0.04, green: 0.17, blue: 0.22, alpha: 1.0),
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(bgGradient,
                           start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                           end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
                           options: [])

    // Ambient cyan/mint glow behind the active tile.
    let glowColors = [
        CGColor(srgbRed: 0.20, green: 0.80, blue: 1.0, alpha: 0.32),
        CGColor(srgbRed: 0.0, green: 1.0, blue: 0.60, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow,
                           startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.32,
                                                y: cardRect.minY + cardRect.height * 0.58),
                           startRadius: 0,
                           endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.32,
                                              y: cardRect.minY + cardRect.height * 0.58),
                           endRadius: cardRect.width * 0.55,
                           options: [])

    // Three signature dwindle tiles inside the squircle.
    let pad = cardRect.width * 0.15
    let gap = cardRect.width * 0.055
    let inner = cardRect.insetBy(dx: pad, dy: pad)
    let leftW = (inner.width - gap) * 0.53
    let rightW = inner.width - leftW - gap
    let rightX = inner.minX + leftW + gap
    let rightH = (inner.height - gap) * 0.5
    let tileRadius = max(2, cardRect.width * 0.075)

    // Top-right tile (frosted glass)
    let topRight = CGRect(x: rightX, y: inner.minY + rightH + gap, width: rightW, height: rightH)
    let topRightPath = CGPath(roundedRect: topRight, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)
    ctx.addPath(topRightPath)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.fillPath()
    ctx.addPath(topRightPath)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.strokePath()

    // Bottom-right tile (frosted mint tint)
    let bottomRight = CGRect(x: rightX, y: inner.minY, width: rightW, height: rightH)
    let bottomRightPath = CGPath(roundedRect: bottomRight, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)
    ctx.addPath(bottomRightPath)
    ctx.setFillColor(CGColor(srgbRed: 0.0, green: 0.95, blue: 0.65, alpha: 0.16))
    ctx.fillPath()
    ctx.addPath(bottomRightPath)
    ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 1.0, blue: 0.72, alpha: 0.34))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.strokePath()

    // Primary left tile (Vindu cyan → mint gradient with bright crisp border)
    let leftTile = CGRect(x: inner.minX, y: inner.minY, width: leftW, height: inner.height)
    let leftPath = CGPath(roundedRect: leftTile, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)
    ctx.saveGState()
    ctx.addPath(leftPath)
    ctx.clip()
    let tileColors = [
        CGColor(srgbRed: 0.20, green: 0.80, blue: 1.0, alpha: 0.96),
        CGColor(srgbRed: 0.0, green: 0.96, blue: 0.62, alpha: 0.96),
    ] as CFArray
    let tileGradient = CGGradient(colorsSpace: colorSpace, colors: tileColors, locations: [0, 1])!
    ctx.drawLinearGradient(tileGradient,
                           start: CGPoint(x: leftTile.minX, y: leftTile.maxY),
                           end: CGPoint(x: leftTile.maxX, y: leftTile.minY),
                           options: [])
    ctx.restoreGState()

    // Top specular highlight inside squircle edge.
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.strokePath()

    ctx.restoreGState()
    return ctx.makeImage()!
}

func renderDMGBackground(scale: Int) -> CGImage {
    let width = 660 * scale
    let height = 400 * scale
    let w = CGFloat(width)
    let h = CGFloat(height)
    let sc = CGFloat(scale)
    let ctx = makeContext(width: width, height: height)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    // Deep atmospheric slate gradient
    let bgColors = [
        CGColor(srgbRed: 0.07, green: 0.08, blue: 0.12, alpha: 1.0),
        CGColor(srgbRed: 0.09, green: 0.12, blue: 0.18, alpha: 1.0),
        CGColor(srgbRed: 0.06, green: 0.09, blue: 0.13, alpha: 1.0),
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])

    // Subtle accent glow in center
    let glowColors = [
        CGColor(srgbRed: 0.20, green: 0.80, blue: 1.0, alpha: 0.14),
        CGColor(srgbRed: 0.0, green: 0.96, blue: 0.62, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow,
                           startCenter: CGPoint(x: w * 0.5, y: h * 0.52),
                           startRadius: 0,
                           endCenter: CGPoint(x: w * 0.5, y: h * 0.52),
                           endRadius: w * 0.42,
                           options: [])

    // Soft glass drop pads behind Vindu.app (x=180) and Applications (x=480)
    // Note: CGContext has bottom-left origin; dmgbuild y=195 from top => y=205 from bottom.
    for cx in [180.0, 480.0] {
        let padSize = 148.0 * sc
        let rect = CGRect(x: cx * sc - padSize / 2, y: 205.0 * sc - padSize / 2, width: padSize, height: padSize)
        let path = CGPath(roundedRect: rect, cornerWidth: 26 * sc, cornerHeight: 26 * sc, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10))
        ctx.setLineWidth(1.2 * sc)
        ctx.strokePath()
    }

    // Crisp horizontal chevron arrow from left pad to right pad
    let arrowY = 205.0 * sc
    let arrowStartX = 280.0 * sc
    let arrowEndX = 380.0 * sc
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(3.5 * sc)
    ctx.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.88, blue: 0.88, alpha: 0.85))
    ctx.move(to: CGPoint(x: arrowStartX, y: arrowY))
    ctx.addLine(to: CGPoint(x: arrowEndX, y: arrowY))
    ctx.move(to: CGPoint(x: arrowEndX - 13 * sc, y: arrowY + 12 * sc))
    ctx.addLine(to: CGPoint(x: arrowEndX, y: arrowY))
    ctx.addLine(to: CGPoint(x: arrowEndX - 13 * sc, y: arrowY - 12 * sc))
    ctx.strokePath()
    ctx.restoreGState()

    // Title & subtle install hint using CoreText/NSGraphicsContext
    let nsContext = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsContext

    let title = "Drag Vindu into Applications" as NSString
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 18 * sc, weight: .semibold),
        .foregroundColor: NSColor(calibratedWhite: 0.96, alpha: 0.94),
    ]
    let titleSize = title.size(withAttributes: titleAttrs)
    title.draw(at: CGPoint(x: (w - titleSize.width) / 2, y: h - 54 * sc), withAttributes: titleAttrs)

    let subtitle = "Dynamic tiling window manager for macOS" as NSString
    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12 * sc, weight: .regular),
        .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 0.68),
    ]
    let subSize = subtitle.size(withAttributes: subAttrs)
    subtitle.draw(at: CGPoint(x: (w - subSize.width) / 2, y: 26 * sc), withAttributes: subAttrs)

    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

// 1. Write AppIcon.appiconset PNGs + Contents.json
let iconSpecs: [(pointSize: Int, scale: Int, filename: String)] = [
    (16, 1, "icon_16x16.png"),
    (16, 2, "icon_16x16@2x.png"),
    (32, 1, "icon_32x32.png"),
    (32, 2, "icon_32x32@2x.png"),
    (128, 1, "icon_128x128.png"),
    (128, 2, "icon_128x128@2x.png"),
    (256, 1, "icon_256x256.png"),
    (256, 2, "icon_256x256@2x.png"),
    (512, 1, "icon_512x512.png"),
    (512, 2, "icon_512x512@2x.png"),
]

var imagesJSON: [[String: String]] = []
for spec in iconSpecs {
    let px = spec.pointSize * spec.scale
    let img = renderAppIcon(size: px)
    try savePNG(img, to: appIconSetURL.appendingPathComponent(spec.filename))
    imagesJSON.append([
        "filename": spec.filename,
        "idiom": "mac",
        "scale": "\(spec.scale)x",
        "size": "\(spec.pointSize)x\(spec.pointSize)",
    ])
}

let appIconContents: [String: Any] = [
    "images": imagesJSON,
    "info": ["author": "xcode", "version": 1],
]
let appIconData = try JSONSerialization.data(withJSONObject: appIconContents, options: [.prettyPrinted, .sortedKeys])
try appIconData.write(to: appIconSetURL.appendingPathComponent("Contents.json"))

let catalogContents: [String: Any] = ["info": ["author": "xcode", "version": 1]]
let catalogData = try JSONSerialization.data(withJSONObject: catalogContents, options: [.prettyPrinted, .sortedKeys])
try catalogData.write(to: rootURL.appendingPathComponent("packaging/Assets.xcassets/Contents.json"))

// 2. Write Retina DMG backgrounds
try savePNG(renderDMGBackground(scale: 1), to: dmgDirURL.appendingPathComponent("bg.png"))
try savePNG(renderDMGBackground(scale: 2), to: dmgDirURL.appendingPathComponent("bg@2x.png"))

print("Generated AppIcon.appiconset and DMG backgrounds.")
