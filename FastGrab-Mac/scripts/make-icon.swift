import AppKit

// Draws the FastGrab app icon into an .iconset folder. Usage: swift make-icon.swift <out.iconset>
// Called with no folder this says so and exits 2. It would trap there, and macOS writes a crash report for a trap.
guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write(Data("usage: swift make-icon.swift <out.iconset>\n".utf8))
    exit(2)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.45, blue: 0.98, alpha: 1),
               ending: NSColor(srgbRed: 0.33, green: 0.24, blue: 0.86, alpha: 1))!.draw(in: shape, angle: -60)

    let frame = body.insetBy(dx: s * 0.17, dy: s * 0.2)
    let dash = NSBezierPath(rect: frame)
    dash.lineWidth = max(1, s * 0.028)
    dash.setLineDash([s * 0.06, s * 0.04], count: 2, phase: 0)
    NSColor.white.setStroke()
    dash.stroke()

    let h = s * 0.085
    NSColor.white.setFill()
    for p in [NSPoint(x: frame.minX, y: frame.minY), NSPoint(x: frame.maxX, y: frame.minY),
              NSPoint(x: frame.minX, y: frame.maxY), NSPoint(x: frame.maxX, y: frame.maxY)] {
        NSBezierPath(roundedRect: NSRect(x: p.x - h / 2, y: p.y - h / 2, width: h, height: h),
                     xRadius: h * 0.2, yRadius: h * 0.2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try render(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
