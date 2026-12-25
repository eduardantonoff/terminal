import AppKit
import SwiftTerm

extension PromptTerminal: PhosphorDisplay {
    var glyphDecay: GlyphDecay? {
        guard !isHiddenOrHasHiddenAncestor, !inLiveResize, owner?.console?.overlay?.isHidden == false,
            crtProfile != .comfort, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            UserDefaults.standard.bool(forKey: "phosphorVariation")
        else {
            afterglow.reset()
            return nil
        }
        return afterglow
    }
}

// Share the renderer's glyph arrays until the row is repainted. No bitmap copies,
// scrollback reads or additional terminal repaints are needed for the fade.
@MainActor final class Afterglow: GlyphDecay {
    private struct Run {
        let font: CTFont
        let glyphs: [CGGlyph]
        let origins: [CGPoint]
        let space: CGGlyph
    }
    private weak var view: PromptTerminal?
    private var rows: [Int: [Run]] = [:]
    private var current: [Run] = []
    private var geometry: (CGSize, Int, CGFloat)?
    private var erased: [(CTFont, CGGlyph, CGPoint)] = []
    private weak var fade: CAShapeLayer?
    private var lastFlash = 0.0

    init(_ view: PromptTerminal) { self.view = view }

    func reset() {
        rows.removeAll()
        current.removeAll()
        erased.removeAll()
        fade?.removeFromSuperlayer()
        fade = nil
        geometry = nil
    }

    func beginFrame(size: CGSize, viewport: Int, cellHeight: CGFloat) {
        let next = (size, viewport, cellHeight)
        if let geometry, geometry != next { reset() }
        geometry = next
    }

    func record(font: CTFont, glyphs: [CGGlyph], origins: [CGPoint]) {
        var code: UniChar = 32
        var space: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font, &code, &space, 1)
        current.append(Run(font: font, glyphs: glyphs, origins: origins, space: space))
    }

    func endRow(_ index: Int) {
        let previous = rows.updateValue(current, forKey: index)
        defer { current = [] }
        guard let previous, erased.count <= 96 else { return }
        if previous.count == current.count
            && zip(previous, current).allSatisfy({
                $0.glyphs == $1.glyphs && $0.origins == $1.origins
            })
        {
            return
        }
        var occupied = Set<CGFloat>()
        for run in current {
            for i in run.glyphs.indices where run.glyphs[i] != run.space {
                occupied.insert(run.origins[i].x)
            }
        }
        for run in previous {
            for i in run.glyphs.indices where run.glyphs[i] != run.space && !occupied.contains(run.origins[i].x) {
                erased.append((run.font, run.glyphs[i], run.origins[i]))
                if erased.count > 96 { return }
            }
        }
    }

    func endFrame() {
        defer { erased.removeAll(keepingCapacity: true) }
        let now = CACurrentMediaTime()
        guard !erased.isEmpty, erased.count <= 96, now - lastFlash > 0.045,
            let view, let layer = view.layer
        else { return }
        let path = CGMutablePath()
        for (font, glyph, origin) in erased {
            if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                path.addPath(outline, transform: CGAffineTransform(translationX: origin.x, y: origin.y))
            }
        }
        guard !path.isEmpty else { return }
        lastFlash = now
        fade?.removeFromSuperlayer()
        let trace = CAShapeLayer()
        trace.name = "phoshor.afterglow"
        trace.frame = view.bounds
        trace.fillColor = inkColor.cgColor
        trace.path = path
        trace.opacity = 0
        let decay = CABasicAnimation(keyPath: "opacity")
        decay.fromValue = crtProfile == .classic ? 0.13 : 0.085
        decay.toValue = 0
        decay.duration = 0.115
        decay.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak trace] in trace?.removeFromSuperlayer() }
        layer.addSublayer(trace)
        trace.add(decay, forKey: "decay")
        CATransaction.commit()
        fade = trace
    }
}

extension PromptTerminal {
    func cursorMoved(from old: CGRect, to next: CGRect) {
        // Only adjacent typing movements leave a trace. Skip scrolls, jumps and resizes.
        guard old.minY == next.minY, old.width > 0, old.height == next.height,
            abs(old.minX - next.minX) <= 2 * old.width,
            window?.firstResponder === self, glyphDecay != nil, let layer
        else { return }
        let trace = CALayer()
        trace.name = "phoshor.cursorTrace"
        trace.frame = CGRect(x: old.minX, y: old.minY, width: 2, height: old.height)
        trace.backgroundColor = caretColor.cgColor
        trace.opacity = 0
        let decay = CABasicAnimation(keyPath: "opacity")
        decay.fromValue = crtProfile == .classic ? 0.17 : 0.11
        decay.toValue = 0
        decay.duration = 0.105
        decay.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak trace] in trace?.removeFromSuperlayer() }
        layer.addSublayer(trace)
        trace.add(decay, forKey: "decay")
        CATransaction.commit()
    }
}
