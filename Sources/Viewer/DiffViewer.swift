import AppKit

private final class DiffPage: NSView {
    override var isFlipped: Bool { true }
    var rows = [DiffRow(note: "Loading…")]
    private let font = PaneTypography.body
    private let keywordFont = displayFont(13, bold: true)
    var sourceColor: NSColor?
    private let small = PaneTypography.caption
    private var edges = [CGFloat]()
    private var gutter: CGFloat = 48
    private var column: CGFloat { floor(bounds.width / 2) }
    private var lineWidth: CGFloat { max(12, column - gutter - 8) }
    private let style: NSParagraphStyle = {
        let p = PaneTypography.codeStyle(font: PaneTypography.body)
        p.lineBreakMode = .byCharWrapping
        return p
    }()

    func reflow(width: CGFloat) {
        frame.size.width = width
        let maxNumber = rows.last(where: { $0.left != nil })?.left?.number ?? 0
        let last = rows.last(where: { $0.right != nil })?.right?.number ?? 0
        gutter = CGFloat(max(3, String(max(maxNumber, last)).count) * 7 + 21)
        edges = [0]
        let size = NSSize(width: lineWidth, height: .greatestFiniteMagnitude)
        let columns = Int(lineWidth / ceil(("M" as NSString).size(withAttributes: [.font: font]).width))
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style]
        for row in rows {
            var height: CGFloat = 22
            for line in [row.left, row.right].compactMap({ $0 }) {
                if line.text.utf8.count <= columns && line.text.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) { continue }
                let rect = (line.text as NSString).boundingRect(
                    with: size, options: .usesLineFragmentOrigin,
                    attributes: attributes)
                height = max(height, ceil(rect.height) + 5)
            }
            edges.append(edges.last! + height)
        }
        frame.size.height = edges.last!
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard edges.count == rows.count + 1 else { return }
        var low = 0, high = rows.count
        while low < high {
            let mid = (low + high) / 2
            if edges[mid + 1] <= dirtyRect.minY { low = mid + 1 } else { high = mid }
        }
        for i in low..<rows.count {
            let y = edges[i]
            if y >= dirtyRect.maxY { break }
            let row = rows[i], height = edges[i + 1] - y
            if let note = row.note {
                (note as NSString).draw(
                    at: P(x: 6, y: y + 3),
                    withAttributes: [
                        .font: small, .foregroundColor: inkColor.withAlphaComponent(0.67),
                    ])
                continue
            }
            for right in [false, true] {
                let x: CGFloat = right ? column : 0
                guard let line = right ? row.right : row.left else { continue }
                let tint =
                    right
                    ? NSColor(srgbRed: 0.53, green: 0.78, blue: 0.62, alpha: 1)
                    : NSColor(srgbRed: 0.86, green: 0.56, blue: 0.62, alpha: 1)
                if row.changed {
                    tint.withAlphaComponent(0.09).setFill()
                    R(x: x, y: y, width: column, height: height).fill()
                }
                let number = String(line.number) as NSString
                number.draw(
                    at: P(x: x + gutter - 19 - number.size(withAttributes: [.font: small]).width, y: y + 4),
                    withAttributes: [.font: small, .foregroundColor: inkColor.withAlphaComponent(0.60)])
                let color = row.changed ? (right ? brightInk : inkColor.withAlphaComponent(0.78)) : inkColor
                if row.changed {
                    ((right ? "+" : "−") as NSString).draw(
                        at: P(x: x + gutter - 13, y: y + 2),
                        withAttributes: [.font: font, .foregroundColor: color])
                }
                let text = NSMutableAttributedString(
                    string: line.text,
                    attributes: [
                        .font: font, .foregroundColor: sourceColor ?? color, .paragraphStyle: style,
                    ])
                for span in line.spans { span.apply(to: text, keywordFont: keywordFont) }
                for range in line.edits {
                    text.addAttribute(.backgroundColor, value: tint.withAlphaComponent(0.24), range: range)
                }
                text.draw(
                    with: R(x: x + gutter, y: y + 2, width: lineWidth, height: height - 2),
                    options: .usesLineFragmentOrigin)
            }
        }
        inkColor.withAlphaComponent(0.12).setFill()
        R(x: column, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill()
    }
}

final class DiffViewer: FilePreview {
    private let page = DiffPage()

    init(frame: NSRect, repository: URL, entry: BrowserEntry) {
        super.init(frame: frame, file: entry.url)
        if CodeSyntax.language(file) != nil { page.sourceColor = CodeSyntax.Tone.plain.color }
        documentView = page
        setAccessibilityLabel("Changes in " + file.lastPathComponent)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard self != nil else { return }
            let rows = GitChanges.diffRows(repository, file: entry) { self == nil }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.page.rows = rows
                self.page.reflow(width: self.contentSize.width)
                self.page.scroll(.zero)
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        if page.frame.width != contentSize.width { page.reflow(width: contentSize.width) }
    }
}
