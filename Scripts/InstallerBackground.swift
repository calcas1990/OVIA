import AppKit

// Finder owns both icons and their filenames. Coordinates below are in points, y up.
let mark = NSImage(contentsOfFile: "Scripts/OVIA-Rounded-Ink.svg")!
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let size = NSSize(width: 720, height: 484)
let paper = NSRect(origin: .zero, size: size)

func ink(_ value: CGFloat) -> NSColor {
    NSColor(srgbRed: value, green: value + 0.016, blue: value + 0.043, alpha: 1)
}

func text(_ string: String, y: CGFloat, pt: CGFloat, gray: CGFloat, spacing: CGFloat = 0) {
    let caption = NSAttributedString(string: string, attributes: [
        .font: NSFont.systemFont(ofSize: pt, weight: .regular),
        .foregroundColor: ink(gray), .kern: spacing
    ])
    caption.draw(at: NSPoint(x: (size.width - caption.size().width) / 2, y: y))
}

for scale in [1, 2] {
    let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 720 * scale,
        pixelsHigh: 484 * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    pixels.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
    NSGradient(starting: NSColor(srgbRed: 0.953, green: 0.96, blue: 0.974, alpha: 1),
               ending: .white)!.draw(in: paper, angle: 90)
    mark.draw(in: NSRect(x: 234, y: 358, width: 252, height: 252 * 504 / 1320))
    text("A lighter way to launch.", y: 334, pt: 14, gray: 0.38, spacing: 0.24)
    let arrow = NSBezierPath()
    arrow.lineWidth = 2.1
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 316, y: 258))
    arrow.line(to: NSPoint(x: 404, y: 258))
    arrow.move(to: NSPoint(x: 393, y: 269))
    arrow.line(to: NSPoint(x: 404, y: 258))
    arrow.line(to: NSPoint(x: 393, y: 247))
    ink(0.5).setStroke()
    arrow.stroke()
    text("Drag OVIA to Applications", y: 100, pt: 14, gray: 0.26, spacing: 0.28)
    text("VERSION 1.0.0 · APPLE SILICON", y: 64, pt: 10.5, gray: 0.43, spacing: 1.4)
    NSGraphicsContext.restoreGraphicsState()
    try pixels.tiffRepresentation!.write(to: output.appendingPathComponent("paper-\(scale).tiff"))
}
