import AppKit
import CoreImage

let displayAppearance = NSAppearance(named: .darkAqua)
let inkColor = NSColor(srgbRed: 0.86, green: 0.87, blue: 0.88, alpha: 1)
let brightInk = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
let screenColor = NSColor(srgbRed: 0.04, green: 0.041, blue: 0.043, alpha: 1)

func surface(_ amount: CGFloat) -> NSColor {
    screenColor.blended(withFraction: amount, of: inkColor) ?? screenColor
}

extension NSView {
    func phosphorFade() {
        guard !UserDefaults.standard.bool(forKey: "reading"),
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, crtProfile != .comfort
        else { return }
        wantsLayer = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.38
        fade.toValue = 1
        fade.duration = 0.12
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer?.add(fade, forKey: "phosphorFade")
    }
}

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
            let pixel = index / 4
            let stagger = ((pixel % side) + (pixel / side) / 2) % 2
            let random = (state >> 16) * UInt32(peak) >> 16
            bytes[index] = UInt8(random) + (stagger == 0 ? peak / 3 : 0)
        }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: bytes as CFData)!, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }
    // Stagger the emitting grains at device-pixel scale. A black alpha mask
    // modulates lit strokes in proportion to their brightness, without adding
    // white noise to unlit glass. Precompute both tiles once for all windows.
    private static let grain = noise(256, peak: 11, seed: 17)
    private static let phosphor = noise(256, peak: 17, seed: 97)
    // These diffuse shadows have the same radial profile at both scales.
    // Rasterize it once, then vary only the position, opacity and diameter.
    private static let falloff: CGImage = {
        let context = CGContext(
            data: nil, width: 256, height: 256, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let gradient = CGGradient(
            colorSpace: CGColorSpaceCreateDeviceGray(),
            colorComponents: [0, 1, 0, 0.84, 0, 0.5, 0, 0.16, 0, 0],
            locations: [0, 0.25, 0.5, 0.75, 1], count: 5)!
        let center = P(x: 128, y: 128)
        context.drawRadialGradient(
            gradient, startCenter: center, startRadius: 0,
            endCenter: center, endRadius: 128, options: [])
        return context.makeImage()!
    }()
    private let drift = CALayer()

    // Four small filtered regions keep the working area at native resolution.
    private let corners: [CALayer] = (0..<4).map { i in
        let corner = CALayer()
        corner.backgroundFilters = [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.1])].compactMap {
            $0
        }
        let mask = CAGradientLayer()
        mask.type = .radial
        mask.startPoint = P(x: i % 2, y: i / 2)
        mask.endPoint = P(x: 1 - i % 2, y: 1 - i / 2)
        mask.colors = [0.42, 0.18, 0].map { NSColor.black.withAlphaComponent($0).cgColor }
        mask.locations = [0, 0.44, 1]
        corner.mask = mask
        return corner
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = min(170, bounds.width * 0.21)
        let h = min(130, bounds.height * 0.28)
        for (i, corner) in corners.enumerated() {
            if corner.superlayer == nil { layer?.insertSublayer(corner, at: 0) }
            corner.frame = R(
                x: i.isMultiple(of: 2) ? 0 : bounds.width - w,
                y: i < 2 ? 0 : bounds.height - h, width: w, height: h)
            corner.mask?.frame = corner.bounds
        }
        CATransaction.commit()
    }

    private func texture(_ c: CGContext, density: CGFloat) {
        c.saveGState()
        c.setBlendMode(.normal)
        let side = 256 / density
        c.interpolationQuality = .none
        c.setAlpha(crtProfile.defaults.grain)
        let tile = crtProfile == .comfort || density < 2 ? Self.grain : Self.phosphor
        c.draw(tile, in: R(x: 0, y: 0, width: side, height: side), byTiling: true)

        c.setAlpha(1)
        c.interpolationQuality = .low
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
                    c.draw(
                        Self.falloff,
                        in: R(
                            x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2))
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
        let soften = crtProfile != .comfort && UserDefaults.standard.bool(forKey: "phosphorVariation")
        for corner in corners { corner.isHidden = !soften }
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
        let first = floor(dirtyRect.minY * density / pitch) * pitch
        for y in stride(from: first, to: dirtyRect.maxY * density, by: pitch) {
            c.fill(R(x: 0, y: y / density, width: bounds.width, height: (pitch * 0.4).rounded() / density))
        }
        c.saveGState()
        c.translateBy(x: bounds.midX, y: bounds.midY)
        c.scaleBy(x: bounds.width / 2, y: bounds.height / 2)
        let tint = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                inkColor.withAlphaComponent(0.022).cgColor, NSColor.black.withAlphaComponent(0).cgColor,
                NSColor.black.withAlphaComponent(0.095).cgColor,
                NSColor.black.withAlphaComponent(0.36).cgColor,
            ] as CFArray, locations: [0, 0.42, 0.72, 1])!
        c.drawRadialGradient(
            tint, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1.42,
            options: .drawsAfterEndLocation)
        c.restoreGState()
        // Broad off-axis reflections on the upper shoulders of the glass.
        if crtProfile != .comfort, UserDefaults.standard.bool(forKey: "phosphorVariation") {
            for (x, strength) in [(CGFloat(0.14), CGFloat(0.044)), (0.91, 0.030)] {
                c.saveGState()
                c.translateBy(x: bounds.width * x, y: -9)
                c.scaleBy(x: bounds.width * 0.38, y: min(144, bounds.height * 0.22))
                let reflection = CGGradient(
                    colorSpace: CGColorSpaceCreateDeviceGray(),
                    colorComponents: [1, strength, 1, strength * 0.3, 1, 0],
                    locations: [0, 0.48, 1], count: 3)!
                c.drawRadialGradient(
                    reflection, startCenter: .zero, startRadius: 0,
                    endCenter: .zero, endRadius: 1, options: [])
                c.restoreGState()
            }
        }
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
                CIFilter(
                    name: "CIBloom",
                    parameters: [
                        kCIInputRadiusKey: 6.0, kCIInputIntensityKey: intensity,
                    ])
            ].compactMap { $0 }
            if UserDefaults.standard.bool(forKey: "phosphorVariation"),
                let exposure = CIFilter(name: "CIExposureAdjust", parameters: [kCIInputEVKey: 0.20])
            {
                filters.append(exposure)
            }
            return filters
        }
        // Tight highlights and a weaker, wider halo from light scattered in the glass.
        let variation = UserDefaults.standard.bool(forKey: "phosphorVariation")
        // The wider bloom collects more light around dense groups of bright glyphs.
        // Bias Balanced toward the outer halo to keep small punctuation distinct.
        let highlights = crtProfile == .balanced ? (1.5, 0.105) : (2.2, 0.19)
        let halo = (7.5, (variation ? 0.16 : 0.14) + (crtProfile == .balanced ? 0.07 : 0))
        var filters: [CIFilter] = [highlights, halo].compactMap {
            radius, intensity in
            CIFilter(
                name: "CIBloom",
                parameters: [
                    kCIInputRadiusKey: radius, kCIInputIntensityKey: intensity * gain,
                ])
        }
        // Compress midtones before scattering light and restore them afterward.
        // This favors bright strokes over dim labels without blurring the source.
        if variation, gain > 0 {
            func curve(_ amount: CGFloat) -> CIFilter? {
                let v = CIVector(x: 0, y: 1 - amount, z: amount, w: 0)
                return CIFilter(
                    name: "CIColorPolynomial",
                    parameters: [
                        "inputRedCoefficients": v, "inputGreenCoefficients": v, "inputBlueCoefficients": v,
                    ])
            }
            if let threshold = curve(0.24), let restore = curve(-0.24) {
                filters.insert(threshold, at: 0)
                filters.append(restore)
            }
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
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        backdrop.blendingMode = .behindWindow
        // Mix the native blur with desktop detail independently of the opacity tint.
        backdrop.alphaValue = 0.5
        backdrop.material = .hudWindow
        backdrop.state = .active
        display.addSubview(backdrop)
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        display.addSubview(tint)
        display.addSubview(self)
        needsLayout = true
        contentFilters = phosphorFilters()
        let glass = Glass(frame: bounds)
        overlay = glass
        glass.isHidden = UserDefaults.standard.bool(forKey: "reading")
        glass.wantsLayer = true
        glass.autoresizingMask = [.width, .height]
        display.addSubview(glass)
        glass.needsLayout = true
        glass.updateDrift()
        return display
    }
}
