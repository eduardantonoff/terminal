import AppKit

enum DockStyle {
    static let width: CGFloat = 414
    static let sideInset: CGFloat = 8
    static let terminalInset: CGFloat = 5
    static func panelWidth(_ paneWidth: CGFloat) -> CGFloat {
        min(width, max(1, paneWidth - 2 * sideInset))
    }
    static let radius: CGFloat = 7
    static let rows = 3
    static let queryHeight: CGFloat = 36
    static let padding = FooterGrid.lastCenter - FooterGrid.pitch / 2

    static func selection(_ band: R) {
        surface(0.145).setFill()
        NSBezierPath(roundedRect: band, xRadius: 3, yRadius: 3).fill()
        brightInk.setFill()
        R(x: band.minX, y: band.minY + 3, width: 2, height: band.height - 6).fill()
    }
}

// The query stays against the bottom of the active pane. Optional results grow upwards.
class DockPanel: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    let count = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let scope = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }
    var queryHeight: CGFloat { DockStyle.queryHeight }
    var trailingControls: CGFloat { 0 }

    init(_ label: String, symbol: String, placeholder: String = "Search…") {
        super.init(frame: R(x: 0, y: 0, width: DockStyle.width, height: DockStyle.queryHeight))
        wantsLayer = true
        layer?.cornerRadius = DockStyle.radius
        layer?.masksToBounds = true
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = inkColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        scope.stringValue = label
        scope.font = displayFont(12)
        scope.textColor = inkColor.withAlphaComponent(0.84)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = displayFont(14)
        field.textColor = brightInk
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: displayFont(14), .foregroundColor: inkColor.withAlphaComponent(0.67),
            ])
        field.setAccessibilityLabel(label)
        field.delegate = self
        count.font = displayFont(11)
        count.alignment = .right
        count.lineBreakMode = .byTruncatingMiddle
        count.textColor = inkColor.withAlphaComponent(0.80)
        [icon, scope, field, count].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        surface(0.065).setFill()
        bounds.fill()
        surface(0.096).setFill()
        R(x: 0, y: bounds.height - queryHeight, width: bounds.width, height: queryHeight).fill()
    }

    override func layout() {
        super.layout()
        let y = bounds.height - queryHeight + DockStyle.queryHeight / 2
        let right = bounds.width - 12 - trailingControls
        // Reserve the counter column independently of the current result number.
        let cw: CGFloat = count.isHidden ? 0 : min(86, max(0, right - 52))
        let sw = max(58, ceil(scope.intrinsicContentSize.width))
        scope.isHidden = right - cw - sw < 122
        icon.isHidden = right - cw < 86
        icon.frame = R(x: 12, y: y - 8, width: 16, height: 16)
        scope.frame = R(x: 35, y: y - 8, width: sw, height: 17)
        let left: CGFloat = scope.isHidden ? (icon.isHidden ? 8 : 35) : scope.frame.maxX + 12
        count.frame = R(x: right - cw, y: y - 7, width: cw, height: 16)
        field.frame = R(x: left, y: y - 9, width: max(1, right - cw - left - 4), height: 20)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
        addCursorRect(field.frame, cursor: .iBeam)
    }

    func focusSearchField() {
        window?.makeFirstResponder(field)
        if window?.isKeyWindow == true {
            field.selectText(nil)
        } else {
            field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
        }
        styleEditor()
    }

    func controlTextDidBeginEditing(_ obj: Notification) { styleEditor() }

    private func styleEditor() {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = brightInk
        editor.selectedTextAttributes = [.backgroundColor: inkColor, .foregroundColor: screenColor]
    }
}
