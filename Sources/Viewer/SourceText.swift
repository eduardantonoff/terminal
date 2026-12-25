import AppKit

// Indexed off the main thread, in the same UTF-16 coordinates as TextKit.
struct SourceIndex {
    var pairs = [Int: Int]()
    var headings = [Int: String]()
    var indents = [Int: Int]()
    var indentWidth = 4
    private static let declaration = try! NSRegularExpression(
        pattern:
            #"^(?:(?:public|private|internal|open|static|final|async|export|default|override|mutating|protected)\s+)*(?:def|class|struct|enum|func|function|protocol|interface|actor|fn|trait|extension)\s+[\w.$]+"#
    )

    init() {}
    init(_ source: String, spans: [CodeSyntax.Span], language: String?) {
        let text = source as NSString
        guard text.length <= 524288 else { return }
        var masked = IndexSet()
        for span in spans where span.tone == .string || span.tone == .comment {
            masked.insert(integersIn: span.range.location..<NSMaxRange(span.range))
        }
        var stack = [(Int, UInt16)]()
        let closing: [UInt16: UInt16] = [40: 41, 91: 93, 123: 125]
        for (i, unit) in source.utf16.enumerated() {
            if let end = closing[unit], !masked.contains(i) {
                stack.append((i, end))
            } else if let (start, end) = stack.last, end == unit, !masked.contains(i) {
                stack.removeLast()
                pairs[start] = i
                pairs[i] = start
            }
        }
        var scopes = [(indent: Int, end: Int?, name: String)]()
        var start = 0
        while start < text.length {
            let row = text.lineRange(for: NSRange(location: start, length: 0))
            defer { start = NSMaxRange(row) }
            var first = start, indent = 0
            while first < NSMaxRange(row) {
                let unit = text.character(at: first)
                if unit == 32 { indent += 1 } else if unit == 9 { indent += 4 - indent % 4 } else { break }
                first += 1
            }
            if indent > 0 { indents[start] = indent }
            if indent == 2 { indentWidth = 2 }
            guard language != nil else { continue }
            let line = text.substring(with: row).trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = scopes.last, last.end.map({ start > $0 }) ?? (!line.isEmpty && indent <= last.indent) {
                scopes.removeLast()
            }
            if let scope = scopes.last { headings[start] = scope.name }
            guard !line.isEmpty, !masked.contains(first),
                let match = Self.declaration.firstMatch(
                    in: line, range: NSRange(location: 0, length: line.utf16.count))
            else { continue }
            let brace = text.range(of: "{", range: row)
            scopes.append(
                (
                    indent, language == "python" ? nil : pairs[brace.location],
                    (line as NSString).substring(with: match.range)
                ))
        }
    }
}

final class SourceText: NSTextView {
    var index = SourceIndex()
    private var active = false
    private var wordPattern: NSRegularExpression?
    private var bracket: Int?
    private static let word = try! NSRegularExpression(pattern: #"^[\p{L}_][\p{L}\p{N}_]*$"#)

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        updateEmphasis()
    }
    func updateEmphasis() {
        active = true
        let selection = selectedRange()
        wordPattern = nil
        bracket = index.pairs[selection.location]
        if bracket == nil, selection.length == 0 { bracket = index.pairs[selection.location - 1] }
        if selection.length > 0, selection.length <= 128, NSMaxRange(selection) <= (string as NSString).length {
            let word = (string as NSString).substring(with: selection)
            let range = NSRange(location: 0, length: selection.length)
            if Self.word.firstMatch(in: word, range: range)?.range == range {
                wordPattern = try? NSRegularExpression(
                    pattern: "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b")
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let manager = layoutManager, let container = textContainer, let font else {
            super.draw(dirtyRect)
            return
        }
        let origin = textContainerOrigin
        let glyphs = manager.glyphRange(
            forBoundingRect: dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let selection = selectedRange()
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        manager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in
            let chars = manager.characterRange(forGlyphRange: range, actualGlyphRange: nil)
            let y = rect.minY + origin.y
            if self.active && NSLocationInRange(selection.location, chars) {
                inkColor.withAlphaComponent(0.048).setFill()
                R(x: 0, y: y, width: self.bounds.width, height: rect.height).fill()
            }
            if let indent = self.index.indents[chars.location] {
                inkColor.withAlphaComponent(0.13).setFill()
                for level in stride(from: 0, to: min(160, indent), by: self.index.indentWidth) {
                    let x = origin.x + container.lineFragmentPadding + CGFloat(level) * space
                    R(x: x.rounded(), y: y, width: 1, height: rect.height).fill()
                }
            }
        }
        func emphasize(_ range: NSRange) {
            let match = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            manager.boundingRect(forGlyphRange: match, in: container).offsetBy(dx: origin.x, dy: origin.y).fill()
        }
        inkColor.withAlphaComponent(0.15).setFill()
        if let bracket, let other = index.pairs[bracket] {
            emphasize(NSRange(location: bracket, length: 1))
            emphasize(NSRange(location: other, length: 1))
        }
        if let wordPattern {
            let visible = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            for hit in wordPattern.matches(in: string, options: [.withTransparentBounds], range: visible)
            where hit.range != selection { emphasize(hit.range) }
        }
        super.draw(dirtyRect)
    }
}
