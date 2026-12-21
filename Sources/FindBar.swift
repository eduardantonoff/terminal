import AppKit
import SwiftTerm

// Lucide 0.468.0 search, chevron-up, chevron-down and x (Assets/Lucide-LICENSE).
private enum FindIcon {
    case search, up, down, close

    func draw(in rect: NSRect, color: NSColor) {
        let path = NSBezierPath()
        switch self {
        case .search:
            path.appendOval(in: R(x: 3, y: 3, width: 16, height: 16))
            path.move(to: P(x: 21, y: 21))
            path.line(to: P(x: 16.7, y: 16.7))
        case .up, .down:
            let y: CGFloat = self == .up ? 15 : 9
            path.move(to: P(x: 6, y: y))
            path.line(to: P(x: 12, y: 24 - y))
            path.line(to: P(x: 18, y: y))
        case .close:
            path.move(to: P(x: 6, y: 6))
            path.line(to: P(x: 18, y: 18))
            path.move(to: P(x: 18, y: 6))
            path.line(to: P(x: 6, y: 18))
        }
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
        let ink = active ? screenColor : inkColor
        if active {
            inkColor.setFill()
            bounds.insetBy(dx: 1, dy: 2).fill()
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

final class FindBar: NSView, TerminalFindBar, NSTextFieldDelegate {
    weak var findBarDelegate: TerminalFindBarDelegate?
    let showsMatchCount = true
    private let field = NSTextField()
    private let count = NSTextField(labelWithString: "")
    private let buttons = (0..<6).map { _ in FindButton(frame: .zero) }
    private var available: CGFloat { min(484, max(1, (superview?.bounds.width ?? 500) - 16)) }
    private var compact: Bool { available < 385 }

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
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: available, height: compact ? 74 : 44)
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

    init() {
        super.init(frame: R(x: 0, y: 0, width: 484, height: 44))
        setContentCompressionResistancePriority(.init(2), for: .horizontal)
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.cornerRadius = 5
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = displayFont(15)
        field.setAccessibilityLabel("Find in terminal")
        field.delegate = self
        addSubview(field)
        count.font = displayFont(12)
        count.alignment = .center
        count.lineBreakMode = .byTruncatingMiddle
        addSubview(count)
        let names = [
            "Match case", "Regular expression", "Whole word", "Previous match (⇧ Return)",
            "Next match (Return)", "Close (Esc)",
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
                button.icon = [FindIcon.up, .down, .close][i - 3]
            }
            addSubview(button)
        }
        layer?.backgroundColor = NSColor(srgbRed: 0.088, green: 0.065, blue: 0.036, alpha: 0.98).cgColor
        layer?.borderColor = inkColor.withAlphaComponent(0.65).cgColor
        field.textColor = brightInk
        field.placeholderAttributedString = NSAttributedString(
            string: "Find",
            attributes: [
                .font: displayFont(15), .foregroundColor: inkColor.withAlphaComponent(0.65),
            ])
        count.textColor = inkColor
        styleEditor()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
        addCursorRect(field.frame, cursor: .iBeam)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let step = min(30, max(1, (w - 16) / 6))
        let start = compact ? (w - 6 * step) / 2 : w - 8 - 6 * step
        let right = compact ? w - 6 : start - 5
        let countWidth = min(84, max(42, right * 0.34))
        let left: CGFloat = w < 220 ? 9 : 36
        field.frame = R(x: left, y: 12, width: max(1, right - countWidth - left - 2), height: 23)
        count.frame = R(x: right - countWidth, y: 14, width: countWidth, height: 19)
        for (i, button) in buttons.enumerated() {
            button.frame = R(x: start + CGFloat(i) * step, y: compact ? 38 : 7, width: step, height: 30)
        }
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        if bounds.width >= 220 {
            FindIcon.search.draw(in: R(x: 8, y: 10, width: 24, height: 24), color: inkColor)
        }
    }

    func focusSearchField() {
        window?.makeFirstResponder(field)
        if window?.isKeyWindow == true {
            field.selectText(nil)
        } else {
            field.currentEditor()?.selectedRange = NSRange(location: searchText.utf16.count, length: 0)
        }
        styleEditor()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        activatePane()
        styleEditor()
    }

    private func styleEditor() {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = brightInk
        editor.selectedTextAttributes = [.backgroundColor: inkColor, .foregroundColor: screenColor]
    }

    func controlTextDidChange(_ obj: Notification) {
        activatePane()
        findBarDelegate?.findBarSearchTextChanged(self)
    }

    func setFindStatus(_ status: TerminalFindStatus) {
        count.toolTip = nil
        count.textColor = inkColor
        switch status {
        case .none: count.stringValue = ""
        case .found: count.stringValue = "…"
        case .matches(let index, let total, let capped):
            let prefix = index == 0 ? "" : "\(index)/"
            count.stringValue = prefix + String(total) + (capped ? "+" : "")
        case .notFound: count.stringValue = "0/0"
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
        case 3, 4: findBarDelegate?.findBar(self, findNext: button.tag == 4)
        default:
            findBarDelegate?.findBarClose(self)
            return
        }
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        activatePane()
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): findBarDelegate?.findBarClose(self)
        case #selector(NSResponder.insertNewline(_:)):
            findBarDelegate?.findBar(
                self, findNext: NSApp.currentEvent?.modifierFlags.contains(.shift) != true)
        default: return false
        }
        return true
    }
}
