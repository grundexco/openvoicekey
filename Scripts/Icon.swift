import AppKit

// Draw the five-bar app mark at each native size so small icons stay crisp.
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        let base = NSBezierPath(roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 195, yRadius: 195)
        let colors = [NSColor(srgbRed: 0.09, green: 0.76, blue: 0.98, alpha: 1),
                      NSColor(srgbRed: 0.12, green: 0.38, blue: 0.95, alpha: 1),
                      NSColor(srgbRed: 0.26, green: 0.17, blue: 0.83, alpha: 1)]
        NSGradient(colors: colors)!.draw(in: base, angle: -55)
        NSColor.white.setFill()
        for (n, height) in [168, 350, 536, 255, 377].enumerated() {
            let frame = NSRect(x: 230 + n * 120, y: 512 - height / 2, width: 84, height: height)
            NSBezierPath(roundedRect: frame, xRadius: 42, yRadius: 42).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = ".build/OpenVoiceKey.iconset/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
