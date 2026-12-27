import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_dmg_bg.swift <output.png>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: args[1])
let width = 620
let height = 380
let scale = 2
let pxW = width * scale
let pxH = height * scale

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: pxW,
    pixelsHigh: pxH,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap\n", stderr)
    exit(1)
}
rep.size = NSSize(width: width, height: height)

NSGraphicsContext.saveGraphicsState()
guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// Soft light macOS installer backdrop gradient
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.968, green: 0.972, blue: 0.982, alpha: 1.0),
    NSColor(srgbRed: 0.922, green: 0.932, blue: 0.952, alpha: 1.0)
])
gradient?.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

// Subtle top radial glow behind icons
let glow = NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.75),
    NSColor.white.withAlphaComponent(0.0)
])
glow?.draw(
    fromCenter: NSPoint(x: Double(width) * 0.5, y: Double(height) * 0.62),
    radius: 0,
    toCenter: NSPoint(x: Double(width) * 0.5, y: Double(height) * 0.62),
    radius: 260,
    options: []
)

// Subtle drop-target rounded plates behind VoidCat (x=175) and Applications (x=445)
// Note: AppKit flipped=false -> y=0 is bottom, Finder y=195 from top => AppKit y = 380 - 195 = 185
let iconCenterY: CGFloat = 188
for centerX in [CGFloat(175), CGFloat(445)] {
    let plateRect = NSRect(x: centerX - 78, y: iconCenterY - 82, width: 156, height: 156)
    let plate = NSBezierPath(roundedRect: plateRect, xRadius: 26, yRadius: 26)
    NSColor.white.withAlphaComponent(0.58).setFill()
    plate.fill()
    NSColor.black.withAlphaComponent(0.06).setStroke()
    plate.lineWidth = 1.0
    plate.stroke()
}

// Clean vector arrow centered between VoidCat and Applications
cg.saveGState()
let arrowY: CGFloat = iconCenterY - 4
let arrowPath = NSBezierPath()
arrowPath.move(to: NSPoint(x: 274, y: arrowY))
arrowPath.line(to: NSPoint(x: 342, y: arrowY))
arrowPath.lineWidth = 3.2
arrowPath.lineCapStyle = .round
NSColor(srgbRed: 0.36, green: 0.40, blue: 0.48, alpha: 0.55).setStroke()
arrowPath.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: 330, y: arrowY + 11))
head.line(to: NSPoint(x: 344, y: arrowY))
head.line(to: NSPoint(x: 330, y: arrowY - 11))
head.lineWidth = 3.2
head.lineCapStyle = .round
head.lineJoinStyle = .round
NSColor(srgbRed: 0.36, green: 0.40, blue: 0.48, alpha: 0.55).setStroke()
head.stroke()
cg.restoreGState()

// Minimalist header title & bilingual install cue
let titleStyle = NSMutableParagraphStyle()
titleStyle.alignment = .center

let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 21, weight: .bold),
    .foregroundColor: NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 0.92),
    .paragraphStyle: titleStyle
]
("VoidCat" as NSString).draw(
    in: NSRect(x: 0, y: 318, width: width, height: 30),
    withAttributes: titleAttrs
)

let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
    .foregroundColor: NSColor(srgbRed: 0.32, green: 0.36, blue: 0.44, alpha: 0.85),
    .paragraphStyle: titleStyle
]
("拖入 Applications 完成安装  ·  Drag to Applications to Install" as NSString).draw(
    in: NSRect(x: 0, y: 28, width: width, height: 22),
    withAttributes: subAttrs
)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try png.write(to: outputURL, options: .atomic)
