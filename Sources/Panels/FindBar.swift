import AppKit
import SwiftTerm

// Lucide 0.468.0 chevron-up and chevron-down (Assets/Lucide-LICENSE).
private enum FindIcon {
    case up, down

    func draw(in rect: NSRect, color: NSColor) {
        let path = NSBezierPath()
        let y: CGFloat = self == .up ? 15 : 9
        path.move(to: P(x: 6, y: y))
        path.line(to: P(x: 12, y: 24 - y))
        path.line(to: P(x: 18, y: y))
        let side = min(rect.width, rect.height, 19)
        var transform = AffineTransform()
        transform.translate(x: rect.midX - side / 2, y: rect.midY - side / 2)
        transform.scale(side / 24)
        path.transform(using: transform)
        path.lineWidth = 1.65
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}

private final class FindButton: NSButton {
    var icon: FindIcon?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let active = isHighlighted || (icon == nil && state == .on)
        let ink = active ? brightInk : inkColor
        if active {
            surface(0.20).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 2), xRadius: 3, yRadius: 3).fill()
        }
        if let icon {
            icon.draw(in: bounds, color: ink)
            return
        }
        let style: [NSAttributedString.Key: Any] = [
            .font: displayFont(13, bold: true), .foregroundColor: ink,
        ]
        let size = (title as NSString).size(withAttributes: style)
        (title as NSString).draw(
            at: P(
                x: (bounds.midX - size.width / 2).rounded(),
                y: (bounds.midY - size.height / 2).rounded()), withAttributes: style)
    }
}

final class FindBar: DockPanel, TerminalFindBar {
    weak var findBarDelegate: TerminalFindBarDelegate?
    let showsMatchCount = true
    private let buttons = (0..<5).map { _ in FindButton(frame: .zero) }
    private var available: CGFloat {
        guard let host = superview else { return DockStyle.width }
        let inset = host is PromptTerminal ? DockStyle.terminalInset : 0
        return DockStyle.panelWidth(host.bounds.width + 2 * inset)
    }
    private var compact: Bool { available < 352 }
    override var queryHeight: CGFloat { DockStyle.queryHeight + (compact ? 30 : 0) }
    override var trailingControls: CGFloat { compact ? 0 : 132 }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        if let parent = superview {
            parent.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: parent)
        }
        invalidateIntrinsicContentSize()
    }

    @objc private func resized() { invalidateIntrinsicContentSize() }

    private func activatePane() {
        if let pane = (superview as? PromptTerminal)?.owner, pane.console?.shell !== pane {
            pane.console?.activate(pane, focus: false)
        }
    }
    override var intrinsicContentSize: NSSize {
        NSSize(width: available, height: queryHeight)
    }

    var searchText: String {
        get { field.stringValue }
        set { field.stringValue = newValue }
    }
    var options: SearchOptions {
        SearchOptions(
            caseSensitive: buttons[0].state == .on, regex: buttons[1].state == .on,
            wholeWord: buttons[2].state == .on)
    }

    init(label: String = "Find in terminal") {
        super.init("Find", symbol: "magnifyingglass", placeholder: "")
        field.setAccessibilityLabel(label)
        setContentCompressionResistancePriority(.init(2), for: .horizontal)
        let names = [
            "Match case", "Regular expression", "Whole word", "Previous match (⇧ Return)",
            "Next match (Return)",
        ]
        for (i, button) in buttons.enumerated() {
            button.isBordered = false
            button.tag = i
            button.toolTip = names[i]
            button.setAccessibilityLabel(names[i])
            button.target = self
            button.action = #selector(pressed(_:))
            if i < 3 {
                button.setButtonType(.toggle)
                button.title = ["Aa", ".*", "W"][i]
            } else {
                button.setButtonType(.momentaryChange)
                button.icon = [FindIcon.up, .down][i - 3]
            }
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let step = min(25, bounds.width / 5)
        let start = compact ? (bounds.width - 5 * step) / 2 : bounds.width - 12 - 5 * step
        for (i, button) in buttons.enumerated() {
            button.frame = R(x: start + CGFloat(i) * step, y: compact ? 34 : 4, width: step, height: 28)
        }
    }

    override func controlTextDidBeginEditing(_ obj: Notification) {
        activatePane()
        super.controlTextDidBeginEditing(obj)
    }

    func controlTextDidChange(_ obj: Notification) {
        activatePane()
        findBarDelegate?.findBarSearchTextChanged(self)
    }

    func setFindStatus(_ status: TerminalFindStatus) {
        count.toolTip = nil
        count.textColor = inkColor.withAlphaComponent(0.8)
        switch status {
        case .none: count.stringValue = ""
        case .found: count.stringValue = "…"
        case .matches(let index, let total, let capped):
            let prefix = index == 0 ? "" : "\(index) / "
            count.stringValue = prefix + String(total) + (capped ? "+" : "")
        case .notFound: count.stringValue = "0 / 0"
        case .message(let message):
            count.stringValue = "Error"
            count.toolTip = message
            count.textColor = .systemOrange
        }
    }

    @objc private func pressed(_ button: NSButton) {
        activatePane()
        switch button.tag {
        case 0...2: findBarDelegate?.findBarOptionsChanged(self)
        default: findBarDelegate?.findBar(self, findNext: button.tag == 4)
        }
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        activatePane()
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): findBarDelegate?.findBarClose(self)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            findBarDelegate?.findBar(self, findNext: selector == #selector(NSResponder.moveDown(_:)))
        case #selector(NSResponder.insertNewline(_:)):
            findBarDelegate?.findBar(
                self, findNext: NSApp.currentEvent?.modifierFlags.contains(.shift) != true)
        default: return false
        }
        return true
    }
}
