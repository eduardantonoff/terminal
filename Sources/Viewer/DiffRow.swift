import Foundation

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
                } else {
                    rows.append(DiffRow(right: line, changed: true))
                }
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
