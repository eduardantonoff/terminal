import AppKit
import SwiftTerm

// The shell supplies labels only. Accepting sends a fixed ZLE binding for the
// row number, never text from terminal output.
final class CommandAssist: NSView {
    struct Choice {
        let word: String
        let hint: String
    }
    private weak var pane: Shell?
    private var observation: TerminalOscObservation?
    let token = UUID().uuidString
    private(set) var choices = [Choice]()
    private(set) var selected = 0
    private var first = 0
    private var visible = 0
    private let padding: CGFloat = 6
    private var rowHeight: CGFloat = 26
    private var wordWidth: CGFloat = 0
    private var stacked = false
    override var isFlipped: Bool { true }

    func connect(_ pane: Shell) {
        self.pane = pane
        isHidden = true
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.masksToBounds = true
        setAccessibilityRole(.list)
        setAccessibilityLabel("Command suggestions")
        observation = pane.terminal.observeOscEvents(codes: [6973]) { [weak self] event in
            guard event.payload.count <= 8192, let message = String(bytes: event.payload, encoding: .utf8) else { return }
            DispatchQueue.main.async { [weak self] in self?.receive(message) }
        }
    }

    private var eligible: Bool {
        guard UserDefaults.standard.bool(forKey: "commandAssist"), let pane, let window, window.firstResponder === pane.terminal,
              !pane.isHiddenOrHasHiddenAncestor, pane.console?.previewView == nil,
              pane.atPrompt, !pane.terminal.canScroll || pane.terminal.scrollPosition >= 0.999 else { return false }
        return true
    }

    private func receive(_ message: String) {
        guard message.hasPrefix(token + ":") else { return }
        dismiss()
        let body = message.dropFirst(token.count + 1)
        guard !body.isEmpty, eligible, body.rangeOfCharacter(from: .controlCharacters) == nil else { return }
        let rows = body.split(separator: ";", omittingEmptySubsequences: false)
        guard rows.count <= 40 else { return }
        var items = [Choice]()
        for row in rows {
            let parts = row.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return }
            items.append(Choice(word: String(parts[0]), hint: String(parts[1])))
        }
        choices = items
        position()
    }

    func dismiss() {
        isHidden = true
        choices.removeAll(keepingCapacity: true)
        first = 0
        selected = 0
    }

    func position() {
        guard let pane, !choices.isEmpty else { return }
        let caret = pane.convert(pane.terminal.caretFrame, from: pane.terminal)
        let area = pane.bounds.insetBy(dx: 7, dy: 5)
        guard area.width >= 172, caret.intersects(area) else { dismiss(); return }
        let width = min(568, area.width)
        stacked = width < 405
        rowHeight = stacked ? 42 : 26
        wordWidth = min(width * 0.42, max(94, CGFloat(choices.map { $0.word.count }.max() ?? 0) * 8.5 + 22))
        // Shell uses AppKit's bottom-left origin. Keep the caret and input unobstructed.
        let above = area.maxY - caret.maxY - 5
        let below = caret.minY - area.minY - 5
        visible = min(7, choices.count, Int((max(above, below) - padding * 2) / rowHeight))
        guard visible > 0 else { dismiss(); return }
        let height = rowHeight * CGFloat(visible) + padding * 2
        let x = max(area.minX, min(caret.minX - 12, area.maxX - width))
        let y = below >= height ? caret.minY - height - 5 : caret.maxY + 5
        frame = NSRect(x: floor(x), y: floor(y), width: width, height: height)
        isHidden = false
        highlight(selected)
    }

    private func highlight(_ index: Int) {
        selected = index
        first = max(0, min(index, max(first, index - visible + 1), choices.count - visible))
        let choice = choices[index]
        setAccessibilityValue(choice.word + ", " + choice.hint)
        needsDisplay = true
    }

    private func accept(_ index: Int) {
        guard eligible, choices.indices.contains(index) else { dismiss(); return }
        dismiss()
        pane?.terminal.send(txt: "\u{1b}[97;\(index + 1)~")
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !isHidden else { return false }
        guard eligible, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        else { dismiss(); return false }
        switch event.keyCode {
        case 125: highlight((selected + 1) % choices.count)
        case 126: highlight((selected + choices.count - 1) % choices.count)
        case 48: accept(selected)
        case 53: dismiss()
        default: dismiss(); return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y - padding
        if y >= 0 && y < CGFloat(visible) * rowHeight { accept(first + Int(y / rowHeight)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        surface(0.043).setFill()
        bounds.fill()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for offset in 0..<visible {
            let index = first + offset
            guard choices.indices.contains(index) else { continue }
            let item = choices[index]
            let y = padding + CGFloat(offset) * rowHeight
            let active = index == selected
            if active {
                surface(0.16).setFill()
                NSRect(x: 5, y: y, width: bounds.width - 10, height: rowHeight).fill()
                brightInk.setFill()
                NSRect(x: 5, y: y, width: 2, height: rowHeight).fill()
            }
            let hintX = stacked ? 14 : wordWidth + 14
            (item.word as NSString).draw(in: NSRect(x: 14, y: y + 4, width: stacked ? bounds.width - 28 : wordWidth - 5, height: 20),
                withAttributes: [.font: displayFont(13, bold: active), .foregroundColor: active ? brightInk : inkColor, .paragraphStyle: style])
            (item.hint as NSString).draw(in: NSRect(x: hintX, y: y + (stacked ? 22 : 5), width: bounds.width - hintX - 12, height: 18),
                withAttributes: [.font: displayFont(12), .foregroundColor: inkColor.withAlphaComponent(active ? 0.94 : 0.70), .paragraphStyle: style])
        }
        if choices.count > visible {
            let scale = rowHeight * CGFloat(visible) / CGFloat(choices.count)
            inkColor.withAlphaComponent(0.4).setFill()
            NSRect(x: bounds.maxX - 3, y: padding + CGFloat(first) * scale, width: 2, height: CGFloat(visible) * scale).fill()
        }
    }
}
