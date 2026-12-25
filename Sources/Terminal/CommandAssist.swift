import AppKit
import SwiftTerm

// The shell supplies labels only. Accepting sends a fixed ZLE binding for the
// row number, never text from terminal output.
final class CommandAssist: NSView {
    private let list = DockList(.suggestions, label: "Command suggestions")
    var choices: [DockItem] { list.items }
    var selected: Int { list.selected }
    private weak var pane: Shell?
    private var observation: TerminalOscObservation?
    let token = UUID().uuidString
    private let padding = DockStyle.padding
    override var isFlipped: Bool { true }

    func connect(_ pane: Shell) {
        self.pane = pane
        isHidden = true
        wantsLayer = true
        layer?.cornerRadius = DockStyle.radius
        layer?.masksToBounds = true
        list.onAccept = { [weak self] index in self?.accept(index) }
        addSubview(list)
        observation = pane.terminal.observeOscEvents(codes: [6973]) { [weak self] event in
            guard event.payload.count <= 8192, let message = String(bytes: event.payload, encoding: .utf8) else {
                return
            }
            DispatchQueue.main.async { [weak self] in self?.receive(message) }
        }
    }

    private var eligible: Bool {
        guard UserDefaults.standard.bool(forKey: "commandAssist"), let pane, let window,
            window.firstResponder === pane.terminal,
            !pane.isHiddenOrHasHiddenAncestor, pane.console?.previewView == nil,
            pane.atPrompt, !pane.terminal.canScroll || pane.terminal.scrollPosition >= 0.999
        else { return false }
        return true
    }

    private func receive(_ message: String) {
        guard message.hasPrefix(token + ":") else { return }
        dismiss()
        let body = message.dropFirst(token.count + 1)
        guard !body.isEmpty, eligible, body.rangeOfCharacter(from: .controlCharacters) == nil else { return }
        let rows = body.split(separator: ";", omittingEmptySubsequences: false)
        guard rows.count <= 40 else { return }
        var items = [DockItem]()
        for row in rows {
            let parts = row.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty else { return }
            items.append(DockItem(title: String(parts[0]), detail: String(parts[1])))
        }
        list.replace(with: items)
        position()
    }

    func dismiss() {
        isHidden = true
        if !choices.isEmpty { list.replace(with: []) }
    }

    func position() {
        guard let pane, !choices.isEmpty else { return }
        guard let rows = pane.terminal.promptRowsFrame() else { dismiss(); return }
        let prompt = pane.convert(rows, from: pane.terminal)
        let area = pane.bounds.insetBy(dx: DockStyle.sideInset, dy: FooterGrid.bottomInset)
        guard area.width >= 172, prompt.intersects(pane.bounds) else { dismiss(); return }
        let width = DockStyle.panelWidth(pane.bounds.width)
        let rowHeight = list.columns.rowHeight(at: width)

        // Shell's origin is bottom left. Only lift the dock if the prompt
        // occupies its rows, without following the cursor across the line.
        let gap: CGFloat = 8
        let above = area.maxY - prompt.maxY - gap
        let below = prompt.minY - area.minY - gap
        let visible = min(DockStyle.rows, choices.count, Int((max(above, below) - padding * 2) / rowHeight))
        guard visible > 0 else { dismiss(); return }
        let height = rowHeight * CGFloat(visible) + padding * 2
        let y = below >= height ? area.minY : prompt.maxY + gap
        frame = NSRect(x: area.midX - width / 2, y: y, width: width, height: height)
        list.place(in: bounds, rows: visible)
        isHidden = false
    }

    private func accept(_ index: Int) {
        guard eligible, choices.indices.contains(index) else { dismiss(); return }
        dismiss()
        pane?.terminal.send(txt: "\u{1b}[97;\(index + 1)~")
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !isHidden else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        else { dismiss(); return false }
        switch event.keyCode {
        case 125, 126:
            guard eligible else { dismiss(); return false }
            list.move(event.keyCode == 125 ? 1 : -1)
        case 48: accept(selected)
        case 53: dismiss()
        default: dismiss(); return false
        }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        surface(0.065).setFill()
        bounds.fill()
    }
}
