// Compiled with SwiftTerm so the same policy runs in both snapshot renderers.
enum PromptSurface {
    static func tint(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> Attribute.Color? {
        let high = Double(max(red, green, blue))
        guard high > 0, high < 128 else { return nil }
        let chroma = (high - Double(min(red, green, blue))) / high
        guard chroma < 0.30 else { return nil }

        // Fade toward the original color for midtones and increasingly
        // saturated backgrounds. Keep distinct shades for stacked panels.
        let strength = min(1, (128 - high) / 64) * min(1, (0.30 - chroma) / 0.20)
        let r = Double(red), g = Double(green), b = Double(blue)
        let gray = 0.2126 * r + 0.7152 * g + 0.0722 * b
        func blend(_ source: Double, _ component: Double) -> UInt8 {
            UInt8((source + strength * (gray * component - source)).rounded())
        }
        return .trueColor(red: blend(r, 1.12), green: blend(g, 0.82), blue: blend(b, 0.46))
    }
}
