import AppKit

struct DockItem {
    let title: String
    let detail: String
    var emphasis: NSRange?
}

// Only the visible slots have views. Arrow presses move the selection, never
// the panel or the field editor. The first index changes at the viewport edge.
final class DockList: NSView {
    enum Columns {
        case suggestions, details, shortcuts, titles

        func stacked(at width: CGFloat) -> Bool {
            width < 335 && (self == .details || self == .suggestions)
        }

        func rowHeight(at width: CGFloat) -> CGFloat {
            FooterGrid.pitch * (stacked(at: width) ? 2 : 1)
        }
    }

    let columns: Columns
    private(set) var items = [DockItem]()
    private(set) var selected = 0
    private(set) var first = 0
    private(set) var capacity = 0
    private(set) var pending = false
    var onSelection: (() -> Void)?
    var onAccept: ((Int) -> Void)?
    private let slots = (0..<DockStyle.rows).map { _ in DockRow(frame: .zero) }
    private var wheelRemainder: CGFloat = 0
    override var isFlipped: Bool { true }

    init(_ columns: Columns, label: String) {
        self.columns = columns
        super.init(frame: .zero)
        setAccessibilityRole(.list)
        setAccessibilityLabel(label)
        for (offset, slot) in slots.enumerated() {
            slot.tag = offset
            slot.isBordered = false
            slot.focusRingType = .none
            slot.isHidden = true
            slot.target = self
            slot.action = #selector(click(_:))
            addSubview(slot)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func place(in rect: NSRect, rows: Int) {
        guard frame != rect || capacity != rows else { return }
        frame = rect
        capacity = rows
        let h = columns.rowHeight(at: rect.width)
        for slot in slots {
            slot.frame = R(
                x: 4, y: floor(DockStyle.padding) + CGFloat(slot.tag) * h,
                width: max(0, rect.width - 8), height: h)
        }
        refresh()
    }

    func replace(with items: [DockItem]) {
        self.items = items
        first = 0
        selected = 0
        wheelRemainder = 0
        pending = false
        alphaValue = 1
        refresh()
    }

    func beginSearch() {
        pending = true
        alphaValue = 0.45
        for slot in slots { slot.isEnabled = false }
    }

    func move(_ step: Int, wrap: Bool = true) {
        guard !pending, !items.isEmpty, capacity > 0 else { return }
        let n = items.count
        let next = wrap ? (selected + (step % n) + n) % n : min(n - 1, max(0, selected + step))
        guard next != selected else { return }
        selected = next
        refresh()
        onSelection?()
    }

    private func refresh() {
        let visible = min(items.count, capacity)
        if visible > 0 {
            first = min(max(0, items.count - visible), min(selected, max(first, selected - visible + 1)))
        }
        for slot in slots {
            slot.isHidden = slot.tag >= visible
            if slot.isHidden { continue }
            let index = first + slot.tag
            slot.isEnabled = !pending
            slot.configure(items[index], columns: columns, active: index == selected)
        }
        if items.indices.contains(selected) {
            let item = items[selected]
            setAccessibilityValue(item.title + " " + item.detail)
        } else {
            setAccessibilityValue(nil)
        }
        needsDisplay = true
    }

    @objc private func click(_ slot: DockRow) {
        let index = first + slot.tag
        guard !pending, !slot.isHidden, items.indices.contains(index) else { return }
        move(index - selected)
        onAccept?(index)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !pending, !items.isEmpty else { return }
        if event.phase.contains(.began) { wheelRemainder = 0 }
        let dy = -event.scrollingDeltaY
        if dy * wheelRemainder < 0 { wheelRemainder = 0 }
        wheelRemainder += event.hasPreciseScrollingDeltas ? dy / columns.rowHeight(at: bounds.width) : dy
        let step = Int(wheelRemainder)
        wheelRemainder -= CGFloat(step)
        if step != 0 { move(step, wrap: false) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard items.count > capacity, capacity > 0 else { return }
        let span = columns.rowHeight(at: bounds.width) * CGFloat(capacity)
        let thumb = min(span, max(4, span * CGFloat(capacity) / CGFloat(items.count)))
        let offset = (span - thumb) * CGFloat(first) / CGFloat(items.count - capacity)
        inkColor.withAlphaComponent(0.4).setFill()
        R(x: bounds.maxX - 3, y: floor(DockStyle.padding + offset), width: 2, height: thumb).fill()
    }
}

private final class DockRow: NSButton {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func scrollWheel(with event: NSEvent) { superview?.scrollWheel(with: event) }
    private var item = DockItem(title: "", detail: "")
    private var columns = DockList.Columns.titles
    private var active = false

    func configure(_ item: DockItem, columns: DockList.Columns, active: Bool) {
        self.item = item
        self.columns = columns
        self.active = active
        let label = item.detail.isEmpty ? item.title : item.title + "  " + item.detail
        if toolTip != label {
            toolTip = label
            setAccessibilityLabel(label)
        }
        setAccessibilitySelected(active)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if active { DockStyle.selection(bounds) }
        let w = max(1, bounds.width - 20)
        let stacked = bounds.height > FooterGrid.pitch && !item.detail.isEmpty
        let split: CGFloat
        switch columns {
        case .suggestions: split = min(146, floor(w * 0.42))
        case .details: split = floor(w / 2)
        case .shortcuts: split = max(1, w - 60)
        case .titles: split = w
        }
        let single = stacked || item.detail.isEmpty
        let titleRect = R(
            x: 10, y: 0, width: single ? w : max(1, split - 10),
            height: stacked ? FooterGrid.pitch : bounds.height)
        label(
            item.title, in: titleRect, font: displayFont(13, bold: active), color: active ? brightInk : inkColor,
            truncate: columns == .suggestions ? .byTruncatingTail : .byTruncatingMiddle)
        guard !item.detail.isEmpty else { return }
        let x = stacked ? 0 : split
        let detailRect = R(
            x: 10 + x, y: stacked ? FooterGrid.pitch : 0,
            width: max(1, w - x), height: FooterGrid.pitch)
        label(
            item.detail, in: detailRect, font: displayFont(12),
            color: inkColor.withAlphaComponent(active ? 0.94 : 0.74),
            truncate: .byTruncatingTail, emphasis: item.emphasis, right: columns == .shortcuts)
    }

    private func label(
        _ text: String, in rect: NSRect, font: NSFont, color: NSColor,
        truncate: NSLineBreakMode, emphasis: NSRange? = nil, right: Bool = false
    ) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = truncate
        style.alignment = right ? .right : .left
        let line = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style,
            ])
        if let emphasis, NSMaxRange(emphasis) <= line.length {
            line.addAttributes(
                [
                    .foregroundColor: brightInk, .font: displayFont(12, bold: true),
                    .backgroundColor: surface(0.22),
                ], range: emphasis)
        }
        let h = ceil(line.size().height)
        line.draw(in: R(x: rect.minX, y: round(rect.midY - h / 2), width: rect.width, height: h))
    }
}
