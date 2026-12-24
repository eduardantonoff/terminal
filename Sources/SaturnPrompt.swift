import AppKit
import SwiftTerm

// Add light to the existing glyphs without modifying the PTY or scrollback.
final class SaturnPrompt: NSView {
    private weak var pane: Shell?
    private var observation: TerminalOscObservation?
    private var timer: Timer?
    private var started: TimeInterval = 0
    private var baseline: CGFloat = 0
    private let command = "saturn"

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func connect(_ pane: Shell) {
        self.pane = pane
        isHidden = true
        let token = pane.assist.token
        observation = pane.terminal.observeOscEvents(codes: [6974]) { [weak self] event in
            guard event.payload.count < 80 else { return }
            let message = String(decoding: event.payload, as: UTF8.self)
            guard message == token + ":start" || message == token + ":stop" else { return }
            DispatchQueue.main.async { [weak self] in self?.setWaiting(message.hasSuffix(":start")) }
        }
    }

    private func setWaiting(_ waiting: Bool) {
        timer?.invalidate()
        timer = nil
        isHidden = true
        guard waiting, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        started = CACurrentMediaTime()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.updatePosition() }
        }
    }

    @MainActor private func updatePosition() {
        guard let pane, pane.running else { setWaiting(false); return }
        let view = pane.terminal
        guard !pane.isHiddenOrHasHiddenAncestor, let anchor = view.waitingCommand(command) else {
            isHidden = true
            return
        }
        frame = pane.convert(anchor.frame, from: view).insetBy(dx: -6, dy: -6)
        baseline = anchor.baseline + 6
        isHidden = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let font = pane?.terminal.font, let context = NSGraphicsContext.current?.cgContext else { return }
        let phase = (CACurrentMediaTime() - started).truncatingRemainder(dividingBy: 2.8) / 2.8
        let center = phase * 10 - 2
        let width = (bounds.width - 12) / CGFloat(command.count)
        context.setFillColor(NSColor.white.cgColor)
        context.setShadow(offset: .zero, blur: 5, color: NSColor.white.cgColor)
        for (index, code) in command.utf16.enumerated() {
            let distance = CGFloat(index) - center
            context.setAlpha(exp(-0.55 * distance * distance))
            var character = code
            var glyph = CGGlyph()
            var origin = CGPoint(x: 6 + CGFloat(index) * width, y: baseline)
            CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
            CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
        }
    }
}
