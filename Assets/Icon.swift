import AppKit

let folder = URL(fileURLWithPath: ".build/Prompt.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let source = NSImage(contentsOfFile: "Assets/Phosphor.png")!
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let canvas = NSRect(x: 0, y: 0, width: px, height: px)
        let unit = CGFloat(px) / 1024
        let face = canvas.insetBy(dx: 100 * unit, dy: 100 * unit)
        let radius = 185 * unit
        NSBezierPath(roundedRect: face, xRadius: radius, yRadius: radius).addClip()
        NSColor.black.setFill()
        face.fill()
        source.draw(
            in: face, from: NSRect(x: 145, y: 135, width: 960, height: 960), operation: .sourceOver,
            fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(
            to: folder.appendingPathComponent(name))
    }
}
