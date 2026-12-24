import AppKit

struct DiffRow {
    struct Line {
        let number: Int
        let text: String
        var edits = [NSRange]()
        var spans: [CodeSyntax.Span] = []
    }
    var left: Line?
    var right: Line?
    var changed = false
    var note: String?

    private static let tokens = try! NSRegularExpression(pattern: #"[\p{L}\p{N}_]+|\s+|\X"#)

    // Compare tokens once during patch parsing. Cap quadratic work on generated lines.
    static func changes(_ before: String, _ after: String) -> (old: [NSRange], new: [NSRange]) {
        guard before.utf16.count + after.utf16.count < 8192 else { return ([], []) }
        func split(_ source: String) -> [(String, NSRange)] {
            let text = source as NSString
            return tokens.matches(in: source, range: NSRange(location: 0, length: text.length))
                .map { (text.substring(with: $0.range), $0.range) }
        }
        let a = split(before), b = split(after)
        guard a.count * b.count < 64000 else { return ([], []) }
        let diff = b.map(\.0).difference(from: a.map(\.0))
        var old = [NSRange](), new = [NSRange]()
        for change in diff {
            switch change {
            case .remove(let i, _, _): old.append(a[i].1)
            case .insert(let i, _, _): new.append(b[i].1)
            }
        }
        return (old, new)
    }

    // Pair adjacent deletions and insertions, leaving gaps on the shorter side.
    static func parse(_ patch: String) -> [DiffRow] {
        var rows = [DiffRow]()
        var old = 0, new = 0, firstRemoval = 0
        var inHunk = false
        for raw in patch.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            if raw.hasPrefix("@@ ") {
                let fields = raw.split(separator: " ")
                func start(_ field: Substring) -> Int {
                    Int(field.dropFirst().prefix(while: { $0.isNumber })) ?? 0
                }
                guard fields.count >= 4 else { continue }
                old = start(fields[1])
                new = start(fields[2])
                let heading = fields.prefix(4).joined(separator: " ")
                rows.append(DiffRow(note: (patch.hasPrefix("STAGED\n") ? "STAGED  " : "") + heading))
                inHunk = true
                firstRemoval = rows.count
                continue
            }
            guard inHunk, let marker = raw.first else { continue }
            let text = raw.dropFirst().replacingOccurrences(of: "\t", with: "    ")
            switch marker {
            case " ":
                rows.append(DiffRow(left: Line(number: old, text: text), right: Line(number: new, text: text)))
                old += 1
                new += 1
                firstRemoval = rows.count
            case "-":
                rows.append(DiffRow(left: Line(number: old, text: text), changed: true))
                old += 1
            case "+":
                let line = Line(number: new, text: text)
                if firstRemoval < rows.count, let left = rows[firstRemoval].left {
                    let edits = changes(left.text, line.text)
                    rows[firstRemoval].left?.edits = edits.old
                    rows[firstRemoval].right = line
                    rows[firstRemoval].right?.edits = edits.new
                }
                else { rows.append(DiffRow(right: line, changed: true)) }
                firstRemoval += 1
                new += 1
            default: break
            }
        }
        if !rows.isEmpty { return rows }
        if patch.contains("Binary files ") { return [DiffRow(note: "Binary file changed")] }
        if patch.contains("diff --git ") { return [DiffRow(note: "No text changes")] }
        return [DiffRow(note: patch)]
    }
}

private final class DiffPage: NSView {
    override var isFlipped: Bool { true }
    var rows = [DiffRow(note: "Loading…")]
    private let font = displayFont(13)
    private let small = displayFont(11)
    private var edges = [CGFloat]()
    private var gutter: CGFloat = 48
    private var column: CGFloat { floor(bounds.width / 2) }
    private var lineWidth: CGFloat { max(12, column - gutter - 8) }
    private let style: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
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
                let rect = (line.text as NSString).boundingRect(with: size, options: .usesLineFragmentOrigin,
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
                (note as NSString).draw(at: P(x: 6, y: y + 3), withAttributes: [
                    .font: small, .foregroundColor: inkColor.withAlphaComponent(0.67)])
                continue
            }
            for right in [false, true] {
                let x: CGFloat = right ? column : 0
                guard let line = right ? row.right : row.left else { continue }
                let tint = right ? NSColor(srgbRed: 0.53, green: 0.78, blue: 0.62, alpha: 1)
                                 : NSColor(srgbRed: 0.86, green: 0.56, blue: 0.62, alpha: 1)
                if row.changed {
                    tint.withAlphaComponent(0.09).setFill()
                    R(x: x, y: y, width: column, height: height).fill()
                }
                let number = String(line.number) as NSString
                number.draw(at: P(x: x + gutter - 19 - number.size(withAttributes: [.font: small]).width, y: y + 4),
                            withAttributes: [.font: small, .foregroundColor: inkColor.withAlphaComponent(0.60)])
                let color = row.changed ? (right ? brightInk : inkColor.withAlphaComponent(0.78)) : inkColor
                if row.changed {
                    ((right ? "+" : "−") as NSString).draw(at: P(x: x + gutter - 13, y: y + 2),
                                                           withAttributes: [.font: font, .foregroundColor: color])
                }
                let text = NSMutableAttributedString(string: line.text, attributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: style])
                for span in line.spans {
                    text.addAttribute(.foregroundColor, value: span.tone.color, range: span.range)
                }
                for range in line.edits {
                    text.addAttribute(.backgroundColor, value: tint.withAlphaComponent(0.24), range: range)
                }
                text.draw(with: R(x: x + gutter, y: y + 2, width: lineWidth, height: height - 2),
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
