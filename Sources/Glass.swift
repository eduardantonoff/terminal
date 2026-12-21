import AppKit
import CoreImage

let displayAppearance = NSAppearance(named: .darkAqua)
let inkColor = NSColor(srgbRed: 1, green: 0.73, blue: 0.31, alpha: 1)
let brightInk = NSColor(srgbRed: 1, green: 0.86, blue: 0.57, alpha: 1)
let screenColor = NSColor(srgbRed: 0.055, green: 0.041, blue: 0.025, alpha: 1)

// The terminal, cursor and instrument panel share one luminous surface.
// Keep the glass above it so the raster stays crisp after light diffusion.
final class Glass: NSView {
    // The grain tile is shared by every window. Its origin is the
    // glass, independent of terminal rows, selections, or scroll position.
    private static func noise(_ side: Int, peak: UInt8, seed: UInt32) -> CGImage {
        var state = seed
        var bytes = Data(count: side * side * 4)
        for index in stride(from: 3, to: bytes.count, by: 4) {
            state = state &* 1_664_525 &+ 1_013_904_223
            bytes[index] = UInt8((state >> 16) * UInt32(peak) >> 16)
        }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: bytes as CFData)!, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }
    private static let grain = noise(256, peak: 11, seed: 17)
    private static let falloff = CGGradient(
        colorSpace: CGColorSpaceCreateDeviceGray(),
        colorComponents: [0, 1, 0, 0.84, 0, 0.5, 0, 0.16, 0, 0],
        locations: [0, 0.25, 0.5, 0.75, 1], count: 5)!
    private let drift = CALayer()

    private func texture(_ c: CGContext, density: CGFloat) {
        c.saveGState()
        c.setBlendMode(.normal)
        let side = 256 / density
        c.interpolationQuality = .none
        c.setAlpha(crtProfile.defaults.grain)
        c.draw(Self.grain, in: R(x: 0, y: 0, width: side, height: side), byTiling: true)

        c.setAlpha(1)
        // Overlap soft gradients at two scales, fixed in glass coordinates.
        // Only the light level varies. No filtering is applied to glyphs.
        c.setFillColor(gray: 0, alpha: 0.04)
        c.fill(bounds)
        for (spacing, opacity) in [(CGFloat(72), CGFloat(0.029)), (270, 0.035)] {
            let radius = spacing * 1.15
            let margin = radius + 0.4 * spacing
            let area = c.boundingBoxOfClipPath.intersection(bounds).insetBy(dx: -margin, dy: -margin)
            guard !area.isNull else { continue }
            for row in Int(floor(area.minY / spacing))...Int(ceil(area.maxY / spacing)) {
                for col in Int(floor(area.minX / spacing))...Int(ceil(area.maxX / spacing)) {
                    var state = UInt32(truncatingIfNeeded: row &* 92821 &+ col &* 104729 &+ Int(spacing))
                    state = (state ^ (state >> 16)) &* 0x7feb_352d
                    func sample() -> CGFloat {
                        state = state &* 1_664_525 &+ 1_013_904_223
                        return CGFloat(state >> 16) / 65535
                    }
                    let center = P(
                        x: (CGFloat(col) + (sample() - 0.5) * 0.8) * spacing,
                        y: (CGFloat(row) + (sample() - 0.5) * 0.8) * spacing)
                    c.setAlpha(opacity * sample())
                    c.drawRadialGradient(
                        Self.falloff, startCenter: center, startRadius: 0,
                        endCenter: center, endRadius: radius, options: [])
                }
            }
        }
        c.restoreGState()
    }

    func updateDrift() {
        let enabled = crtProfile == .classic && !isHidden && UserDefaults.standard.bool(forKey: "phosphorVariation")
        let motion = enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let time = ProcessInfo.processInfo.systemUptime
        let wave = 0.7 * sin(time * 0.31) + 0.3 * sin(time * 0.17)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if drift.superlayer == nil {
            drift.backgroundColor = NSColor.black.cgColor
            drift.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(drift)
        }
        drift.frame = bounds
        drift.opacity = enabled ? Float(0.01 + (motion ? 0.01 * wave : 0)) : 0
        CATransaction.commit()
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let c = NSGraphicsContext.current!.cgContext
        let density = window?.backingScaleFactor ?? 2
        if UserDefaults.standard.bool(forKey: "phosphorVariation") {
            texture(c, density: density)
        }
        let pitch = max(2, (2.5 * density).rounded())
        c.setFillColor(NSColor.black.withAlphaComponent(scanlineOpacity).cgColor)
        for y in stride(from: 0.0, to: bounds.height * density, by: pitch) {
            c.fill(R(x: 0, y: y / density, width: bounds.width, height: (pitch * 0.4).rounded() / density))
        }
        c.saveGState()
        c.translateBy(x: bounds.midX, y: bounds.midY)
        c.scaleBy(x: bounds.width / 2, y: bounds.height / 2)
        let tint = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                inkColor.withAlphaComponent(0.022).cgColor, NSColor.black.withAlphaComponent(0).cgColor,
                NSColor.black.withAlphaComponent(0.12).cgColor,
                NSColor.black.withAlphaComponent(0.56).cgColor,
            ] as CFArray, locations: [0, 0.55, 0.78, 1])!
        c.drawRadialGradient(
            tint, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1.42,
            options: .drawsAfterEndLocation)
        c.restoreGState()
        // A faint reflection along the curved upper lip, clear of the text.
        if crtProfile == .balanced, UserDefaults.standard.bool(forKey: "phosphorVariation") {
            c.saveGState()
            c.translateBy(x: bounds.midX, y: 4)
            c.scaleBy(x: bounds.width * 0.49, y: 26)
            let reflection = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [NSColor.white.withAlphaComponent(0.042).cgColor,
                         NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                locations: [0, 1])!
            c.drawRadialGradient(reflection, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1,
                                 options: [])
            c.restoreGState()
        }
        // Block bloom outside the rounded phosphor area.
        let rim = NSBezierPath(rect: bounds)
        rim.append(NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: 44, yRadius: 44))
        rim.windingRule = .evenOdd
        NSColor.black.setFill()
        rim.fill()
    }
}

extension Console {
    func phosphorFilters() -> [CIFilter] {
        if UserDefaults.standard.bool(forKey: "reading") { return [] }
        let gain = glowLevel * (UserDefaults.standard.bool(forKey: profileKey("softGlow")) ? 0.48 : 1.0)
        if crtProfile == .comfort {
            // One broad halo avoids spreading light across adjacent strokes.
            let intensity = 0.33 * gain
            var filters = [
                CIFilter(name: "CIBloom", parameters: [
                    kCIInputRadiusKey: 6.0, kCIInputIntensityKey: intensity]),
            ].compactMap { $0 }
            if UserDefaults.standard.bool(forKey: "phosphorVariation"),
                let exposure = CIFilter(name: "CIExposureAdjust", parameters: [kCIInputEVKey: 0.20]) {
                filters.append(exposure)
            }
            return filters
        }
        // Tight highlights and a weaker, wider halo from light scattered in the glass.
        let variation = UserDefaults.standard.bool(forKey: "phosphorVariation")
        // The wider bloom collects more light around dense groups of bright glyphs.
        // Bias Balanced toward the outer halo to keep small punctuation distinct.
        let highlights = crtProfile == .balanced ? (1.6, 0.12) : (2.2, 0.19)
        let halo = (7.5, (variation ? 0.16 : 0.14) + (crtProfile == .balanced ? 0.07 : 0))
        var filters: [CIFilter] = [highlights, halo].compactMap {
            radius, intensity in
            CIFilter(
                name: "CIBloom",
                parameters: [
                    kCIInputRadiusKey: radius, kCIInputIntensityKey: intensity * gain,
                ])
        }
        // Offset the mean attenuation of the texture in linear light.
        if variation, let exposure = CIFilter(name: "CIExposureAdjust", parameters: [kCIInputEVKey: 0.26]) {
            filters.append(exposure)
        }
        return filters
    }

    func makeDisplay() -> NSView {
        let display = NSView(frame: bounds)
        display.wantsLayer = true
        wantsLayer = true
        autoresizingMask = [.width, .height]
        display.addSubview(self)
        addSubview(runner)
        needsLayout = true
        contentFilters = phosphorFilters()
        let glass = Glass(frame: bounds)
        overlay = glass
        glass.isHidden = UserDefaults.standard.bool(forKey: "reading")
        glass.wantsLayer = true
        glass.autoresizingMask = [.width, .height]
        display.addSubview(glass)
        glass.updateDrift()
        return display
    }
}
