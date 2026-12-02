import AppKit
import CoreGraphics

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: make_icon <output.png>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

// Clear canvas
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

// macOS squircle inset
let inset: CGFloat = 92
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = CGPath(roundedRect: rect, cornerWidth: 196, cornerHeight: 196, transform: nil)

ctx.saveGState()
ctx.addPath(path)
ctx.clip()

// Indigo -> Violet -> Coral gradient background
let colors = [
    CGColor(red: 0.24, green: 0.18, blue: 0.78, alpha: 1.0),
    CGColor(red: 0.44, green: 0.26, blue: 0.94, alpha: 1.0),
    CGColor(red: 0.92, green: 0.34, blue: 0.48, alpha: 1.0)
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.58, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )
}
ctx.restoreGState()

// Subtle inner highlight border
ctx.saveGState()
ctx.addPath(path)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
ctx.setLineWidth(12)
ctx.strokePath()
ctx.restoreGState()

// Stylized screen frame
let screenRect = CGRect(x: 245, y: 315, width: 534, height: 394)
let screenPath = CGPath(roundedRect: screenRect, cornerWidth: 44, cornerHeight: 44, transform: nil)
ctx.saveGState()
ctx.addPath(screenPath)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.fillPath()
ctx.addPath(screenPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
ctx.setLineWidth(20)
ctx.strokePath()
ctx.restoreGState()

// Circular camera bubble overlapping bottom-left of screen
let bubbleCenter = CGPoint(x: 345, y: 345)
let bubbleRadius: CGFloat = 148
let bubbleRect = CGRect(
    x: bubbleCenter.x - bubbleRadius,
    y: bubbleCenter.y - bubbleRadius,
    width: bubbleRadius * 2,
    height: bubbleRadius * 2
)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.38))
ctx.setFillColor(CGColor(red: 0.10, green: 0.10, blue: 0.16, alpha: 1.0))
ctx.fillEllipse(in: bubbleRect)
ctx.restoreGState()

ctx.saveGState()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
ctx.setLineWidth(20)
ctx.strokeEllipse(in: bubbleRect)
ctx.restoreGState()

// Record dot inside bubble
let dotRadius: CGFloat = 54
let dotRect = CGRect(
    x: bubbleCenter.x - dotRadius,
    y: bubbleCenter.y - dotRadius,
    width: dotRadius * 2,
    height: dotRadius * 2
)
ctx.setFillColor(CGColor(red: 1.0, green: 0.27, blue: 0.32, alpha: 1.0))
ctx.fillEllipse(in: dotRect)

guard let image = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: image)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

try pngData.write(to: URL(fileURLWithPath: outputPath))
