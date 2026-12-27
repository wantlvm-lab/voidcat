import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputICNS = URL(fileURLWithPath: args[1])
let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("VoidCatIcon-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let cgSize = CGSize(width: size, height: size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    rep.size = cgSize
    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(size)

    // Warm off-white macOS squircle background
    let inset = s * 0.06
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = s * 0.22
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.setFillColor(NSColor(calibratedRed: 0.985, green: 0.982, blue: 0.968, alpha: 1.0).cgColor)
    ctx.addPath(bgPath)
    ctx.fillPath()

    ctx.setStrokeColor(NSColor(calibratedWhite: 0.0, alpha: 0.08).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(bgPath)
    ctx.strokePath()

    // Clip to squircle for clean silhouette
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    // Pitch-black VoidCat silhouette (sitting/peeking iconic head + ears + curled tail)
    ctx.setFillColor(NSColor.black.cgColor)

    // Body + neck silhouette rising from bottom right
    let bodyPath = CGMutablePath()
    bodyPath.move(to: CGPoint(x: s * 0.36, y: s * 0.06))
    bodyPath.addCurve(
        to: CGPoint(x: s * 0.42, y: s * 0.56),
        control1: CGPoint(x: s * 0.36, y: s * 0.30),
        control2: CGPoint(x: s * 0.38, y: s * 0.45)
    )
    bodyPath.addLine(to: CGPoint(x: s * 0.74, y: s * 0.56))
    bodyPath.addCurve(
        to: CGPoint(x: s * 0.76, y: s * 0.06),
        control1: CGPoint(x: s * 0.78, y: s * 0.38),
        control2: CGPoint(x: s * 0.78, y: s * 0.20)
    )
    bodyPath.closeSubpath()
    ctx.addPath(bodyPath)
    ctx.fillPath()

    // Head oval
    let headRect = CGRect(x: s * 0.30, y: s * 0.42, width: s * 0.48, height: s * 0.36)
    ctx.fillEllipse(in: headRect)

    // Pointed triangular ears
    let leftEar = CGMutablePath()
    leftEar.move(to: CGPoint(x: s * 0.34, y: s * 0.67))
    leftEar.addLine(to: CGPoint(x: s * 0.36, y: s * 0.89))
    leftEar.addLine(to: CGPoint(x: s * 0.51, y: s * 0.73))
    leftEar.closeSubpath()
    ctx.addPath(leftEar)
    ctx.fillPath()

    let rightEar = CGMutablePath()
    rightEar.move(to: CGPoint(x: s * 0.57, y: s * 0.73))
    rightEar.addLine(to: CGPoint(x: s * 0.72, y: s * 0.89))
    rightEar.addLine(to: CGPoint(x: s * 0.74, y: s * 0.67))
    rightEar.closeSubpath()
    ctx.addPath(rightEar)
    ctx.fillPath()

    // Curled tail on left
    let tailPath = CGMutablePath()
    tailPath.move(to: CGPoint(x: s * 0.40, y: s * 0.16))
    tailPath.addCurve(
        to: CGPoint(x: s * 0.20, y: s * 0.34),
        control1: CGPoint(x: s * 0.25, y: s * 0.16),
        control2: CGPoint(x: s * 0.17, y: s * 0.24)
    )
    tailPath.addCurve(
        to: CGPoint(x: s * 0.28, y: s * 0.40),
        control1: CGPoint(x: s * 0.21, y: s * 0.41),
        control2: CGPoint(x: s * 0.26, y: s * 0.42)
    )
    ctx.setStrokeColor(NSColor.black.cgColor)
    ctx.setLineWidth(s * 0.055)
    ctx.setLineCap(.round)
    ctx.addPath(tailPath)
    ctx.strokePath()

    // Expressive deadpan half-closed white eyes
    let leftEyeRect = CGRect(x: s * 0.36, y: s * 0.55, width: s * 0.13, height: s * 0.10)
    let rightEyeRect = CGRect(x: s * 0.55, y: s * 0.55, width: s * 0.13, height: s * 0.10)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: leftEyeRect)
    ctx.fillEllipse(in: rightEyeRect)

    // Flat deadpan eyelids covering top third of eyes
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fill(CGRect(x: s * 0.34, y: s * 0.615, width: s * 0.17, height: s * 0.055))
    ctx.fill(CGRect(x: s * 0.53, y: s * 0.615, width: s * 0.17, height: s * 0.055))

    // Pupils
    let pSize = s * 0.042
    ctx.fillEllipse(in: CGRect(x: s * 0.405, y: s * 0.568, width: pSize, height: pSize))
    ctx.fillEllipse(in: CGRect(x: s * 0.595, y: s * 0.568, width: pSize, height: pSize))

    // Fine whiskers on left cheek
    ctx.setStrokeColor(NSColor.black.cgColor)
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.setLineCap(.round)
    let whiskerStarts: [(CGPoint, CGPoint)] = [
        (CGPoint(x: s * 0.32, y: s * 0.55), CGPoint(x: s * 0.18, y: s * 0.58)),
        (CGPoint(x: s * 0.32, y: s * 0.52), CGPoint(x: s * 0.17, y: s * 0.52)),
        (CGPoint(x: s * 0.32, y: s * 0.49), CGPoint(x: s * 0.19, y: s * 0.45)),
    ]
    for (p1, p2) in whiskerStarts {
        ctx.move(to: p1)
        ctx.addLine(to: p2)
        ctx.strokePath()
    }

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in specs {
    guard let data = renderIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try process.run()
process.waitUntilExit()

try? FileManager.default.removeItem(at: tempDir)

if process.terminationStatus != 0 {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
