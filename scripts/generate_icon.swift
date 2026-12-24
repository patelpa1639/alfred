#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO

// Draws Alfred's icon and writes every file made from it. Run it from the repo root:
//
//     swift scripts/generate_icon.swift
//
// The icon is flat rings spreading from the tip of a white pointer. At 32 px and below it has fewer
// rings and a bigger pointer, so it stays clear. Mac files keep the usual margin and shadow around the
// icon; Windows and Linux files fill the whole square.

/// Everything is drawn on a 1024-point square with (0, 0) at the top left.
struct Artwork {
    let tip: CGFloat
    /// From the outside in, each circle around the tip.
    let rings: [(radius: CGFloat, color: UInt32)]
    let pointer: [CGPoint]
    let pointerOutline: CGFloat

    static let regular = Artwork(
        tip: 512,
        rings: [(620, 0x052E24), (470, 0x064E3B), (355, 0x059669), (255, 0x10B981), (165, 0x34D399)],
        pointer: [],
        pointerOutline: 64
    )
    static let small = Artwork(
        tip: 512,
        rings: [(560, 0x064E3B), (380, 0x059669), (220, 0x10B981)],
        pointer: [],
        pointerOutline: 86
    )
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A square with continuous corners, like the system's own icons.
let tile: CGPath = {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 671.8, y: 0))
    let curves: [[CGFloat]] = [
        [773.21, 0, 823.92, 0, 878.5, 17.26], [938.1, 38.95, 985.05, 85.9, 1006.74, 145.5],
        [1024, 200.08, 1024, 250.79, 1024, 352.2], [1024, 671.8],
        [1024, 773.21, 1024, 823.92, 1006.74, 878.5], [985.05, 938.1, 938.1, 985.05, 878.5, 1006.74],
        [823.92, 1024, 773.21, 1024, 671.8, 1024], [352.2, 1024],
        [250.79, 1024, 200.08, 1024, 145.5, 1006.74], [85.9, 985.05, 38.95, 938.1, 17.26, 878.5],
        [0, 823.92, 0, 773.21, 0, 671.8], [0, 352.2],
        [0, 250.79, 0, 200.08, 17.26, 145.5], [38.95, 85.9, 85.9, 38.95, 145.5, 17.26],
        [200.08, 0, 250.79, 0, 352.2, 0]
    ]
    for c in curves {
        if c.count == 2 {
            path.addLine(to: CGPoint(x: c[0], y: c[1]))
        } else {
            path.addCurve(to: CGPoint(x: c[4], y: c[5]), control1: CGPoint(x: c[0], y: c[1]), control2: CGPoint(x: c[2], y: c[3]))
        }
    }
    path.closeSubpath()
    return path
}()

func draw(_ art: Artwork, in context: CGContext, pixelsPerPoint: CGFloat) {
    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.setFillColor(color(0x041612))
    context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    for ring in art.rings {
        context.setFillColor(color(ring.color))
        context.fillEllipse(in: CGRect(x: art.tip - ring.radius, y: art.tip - ring.radius, width: ring.radius * 2, height: ring.radius * 2))
    }

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14 * pixelsPerPoint), blur: 36 * pixelsPerPoint, color: color(0x022C22, alpha: 0.55))
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(art.pointerOutline)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    // Geometric "A" chevron
    context.move(to: CGPoint(x: 300, y: 745))
    context.addLine(to: CGPoint(x: 512, y: 265))
    context.addLine(to: CGPoint(x: 724, y: 745))
    context.strokePath()
    // Signal crossbar
    context.setLineWidth(art.pointerOutline * 0.85)
    context.move(to: CGPoint(x: 386, y: 590))
    context.addLine(to: CGPoint(x: 638, y: 590))
    context.strokePath()
    // Top signal pulse arc
    context.setLineWidth(art.pointerOutline * 0.72)
    context.setStrokeColor(color(0xA7F3D0))
    context.addArc(center: CGPoint(x: 512, y: 270), radius: 112, startAngle: 215 * .pi / 180, endAngle: 325 * .pi / 180, clockwise: false)
    context.strokePath()
    context.endTransparencyLayer()
    context.restoreGState()

    // A fine emerald-white light edge, brightest at the top.
    context.addPath(tile)
    context.setLineWidth(12)
    context.replacePathWithStrokedPath()
    context.clip()
    let edge = CGGradient(
        colorsSpace: sRGB,
        colors: [color(0x6EE7B7, alpha: 0.65), color(0x34D399, alpha: 0.14), color(0x10B981, alpha: 0.22)] as CFArray,
        locations: [0, 0.45, 1]
    )!
    context.drawLinearGradient(edge, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
    context.restoreGState()
}

func png(size: Int, macMargin: Bool) -> Data {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    var scale = CGFloat(size) / 1024
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)
    let art = size <= 32 ? Artwork.small : Artwork.regular
    if macMargin {
        context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: color(0x000000, alpha: 0.3))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: 0.8047, y: 0.8047)
        scale *= 0.8047
        draw(art, in: context, pixelsPerPoint: scale)
        context.endTransparencyLayer()
    } else {
        draw(art, in: context, pixelsPerPoint: scale)
    }

    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination), "The image could not be written as a PNG")
    return data as Data
}

func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value) { Data($0) } }

/// A Mac icon file, written by Apple's own tool. It has no 16 and 32 px pictures for screens that are not Retina: macOS
/// makes those from the larger ones. Given its own, it draws a PNG as coloured noise and puts a grey plate behind the rest.
func icns() throws -> Data {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("alfred-\(UUID().uuidString)")
    let iconset = folder.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for points in [16, 32, 128, 256, 512] {
        if points > 32 {
            try png(size: points, macMargin: true).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
        }
        try png(size: points * 2, macMargin: true).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
    }
    let result = folder.appendingPathComponent("AppIcon.icns")
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", result.path]
    try tool.run()
    tool.waitUntilExit()
    precondition(tool.terminationStatus == 0, "iconutil could not write the Mac icon")
    return try Data(contentsOf: result)
}

/// A Windows icon file: one PNG per size.
func ico() -> Data {
    let sizes = [16, 24, 32, 48, 64, 128, 256]
    var header = bytes(UInt16(0).littleEndian) + bytes(UInt16(1).littleEndian) + bytes(UInt16(sizes.count).littleEndian)
    var body = Data()
    for size in sizes {
        let image = png(size: size, macMargin: false)
        let side = UInt8(size == 256 ? 0 : size)
        header += Data([side, side, 0, 0]) + bytes(UInt16(1).littleEndian) + bytes(UInt16(32).littleEndian)
        header += bytes(UInt32(image.count).littleEndian) + bytes(UInt32(6 + 16 * sizes.count + body.count).littleEndian)
        body += image
    }
    return header + body
}

let files: [(path: String, data: Data)] = [
    ("Resources/AppIcon.icns", try icns()),
    ("docs/icon.png", png(size: 512, macMargin: true))
]
for file in files {
    let url = URL(fileURLWithPath: file.path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try file.data.write(to: url, options: .atomic)
    print("Wrote \(file.path) (\(file.data.count) bytes)")
}
