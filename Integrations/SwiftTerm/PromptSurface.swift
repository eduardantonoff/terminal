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
        return .trueColor(red: blend(r, 0.88), green: blend(g, 0.91), blue: blend(b, 0.94))
    }
}

import AppKit
import CoreText

// Observe only shaped, visible glyphs from the Core Graphics renderer.
@MainActor public protocol PhosphorDisplay: AnyObject {
    var glyphDecay: GlyphDecay? { get }
    func cursorMoved(from: CGRect, to: CGRect)
}

@MainActor public protocol GlyphDecay: AnyObject {
    func beginFrame(size: CGSize, viewport: Int, cellHeight: CGFloat)
    func record(font: CTFont, glyphs: [CGGlyph], origins: [CGPoint])
    func endRow(_ index: Int)
    func endFrame()
}

extension TerminalView {
    // SwiftTerm keeps these injectable pasteboards internal to its module.
    @MainActor public func configurePasteboards(find: NSPasteboard, clipboard: NSPasteboard, primary: NSPasteboard) {
        findPasteboard = find
        selectionPasteboard = clipboard
        primarySelectionPasteboard = primary
    }

    // A completion can arrive before the next display tick. Read the live
    // buffer, including wrapped rows, instead of the last drawn caret.
    @MainActor public func promptRowsFrame() -> CGRect? {
        guard let cell = cellDimension else { return nil }
        return withTerminal { terminal in
            guard terminal.buffer.yDisp == terminal.buffer.yBase else { return nil }
            let last = terminal.getCursorLocation().y
            var first = last
            while first > 0 && terminal.getLine(row: first)?.isWrapped == true { first -= 1 }
            return CGRect(
                x: 0, y: bounds.maxY - CGFloat(last + 1) * cell.height,
                width: bounds.width, height: CGFloat(last - first + 1) * cell.height)
        }
    }

    // Locate the command immediately above the waiting cursor, including soft wraps.
    @MainActor public func waitingCommand(_ name: String) -> (frame: CGRect, baseline: CGFloat)? {
        guard let cell = cellDimension else { return nil }
        let row = withTerminal { terminal -> Int? in
            guard terminal.buffer.yDisp == terminal.buffer.yBase else { return nil }
            var row = terminal.getCursorLocation().y - 1
            while row > 0 && terminal.getLine(row: row)?.isWrapped == true { row -= 1 }
            guard row >= 0 else { return nil }
            for (col, character) in name.enumerated() {
                guard terminal.getCharacter(col: col, row: row) == character else { return nil }
            }
            return row
        }
        guard let row else { return nil }
        let frame = CGRect(
            x: 0, y: bounds.maxY - CGFloat(row + 1) * cell.height,
            width: CGFloat(name.count) * cell.width, height: cell.height)
        return (frame, baselineOffset)
    }
}

extension PromptSurface {
    // Saturn's BORDER color, shared by panels and tables. Leave other box styles alone.
    static func drawReplyCorner(
        _ code: UInt32, color: NSColor, in context: CGContext,
        origin: CGPoint, width: Int, height: Int,
        thickness: Int, scale: CGFloat
    ) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB),
            (rgb.redComponent * 255).rounded() == 98,
            (rgb.greenComponent * 255).rounded() == 105,
            (rgb.blueComponent * 255).rounded() == 110,
            min(width, height) > thickness
        else { return false }

        // Match SwiftTerm's pixel snapping at both ends of the corner.
        let half = CGFloat(thickness) / 2
        let x = CGFloat((width - thickness) / 2) + half
        let y = CGFloat((height - thickness) / 2) + half
        let dx: CGFloat = code == 0x256D || code == 0x2570 ? 1 : -1
        let dy: CGFloat = code == 0x256D || code == 0x256E ? 1 : -1
        let rx = dx > 0 ? CGFloat(width) - x : x
        let end = dy > 0 ? CGFloat(height) - y : y
        let ry = min(end, CGFloat(width) * 0.78)
        let k: CGFloat = 0.55228475  // Quarter ellipse in a single cubic segment.

        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x + x / scale, y: origin.y + (CGFloat(height) - y) / scale)
        context.scaleBy(x: dx / scale, y: -dy / scale)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(CGFloat(thickness))
        context.setLineCap(.butt)
        context.move(to: CGPoint(x: rx, y: 0))
        context.addCurve(
            to: CGPoint(x: 0, y: ry),
            control1: CGPoint(x: rx * (1 - k), y: 0),
            control2: CGPoint(x: 0, y: ry * (1 - k)))
        context.addLine(to: CGPoint(x: 0, y: end))
        context.strokePath()
        return true
    }
}
