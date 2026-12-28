import Foundation

// The filtered command stays intact. Only this read-only presentation is reformatted.
struct CodexCommandLayout {
    enum Style { case shell, continuation, code }
    struct Part: Identifiable {
        let style: Style
        let value: AttributedString
        let id: Int  // UTF-16 offset in the visible, searchable text
    }

    let original: AttributedString
    private(set) var parts = [Part]()
    private(set) var visible = ""

    init(_ text: String) {
        let parsed = CodexSyntax.shell(text)
        original = parsed.value
        let source = text as NSString
        var cursor = 0
        for block in parsed.blocks {
            let end = block.range.location
            appendShell(source, from: cursor, to: end, breaks: parsed.breaks)
            let code = source.substring(with: block.range)
            if let formatted = Self.format(code, file: block.file), formatted != code {
                append(CodexSyntax.highlight(formatted, file: block.file), as: .code)
            } else if let range = Range(block.range, in: original) {
                append(AttributedString(original[range]), as: .code)
            }
            cursor = NSMaxRange(block.range)
        }
        appendShell(source, from: cursor, to: source.length, breaks: parsed.breaks)
    }

    private mutating func append(_ value: AttributedString, as style: Style) {
        if !parts.isEmpty { visible.append("\n") }
        parts.append(Part(style: style, value: value, id: visible.utf16.count))
        visible += String(value.characters)
    }

    private mutating func appendShell(_ source: NSString, from: Int, to: Int, breaks: [Int]) {
        var start = from, end = to
        if start > 0 { start = NSMaxRange(source.lineRange(for: NSRange(location: start, length: 0))) }
        if end < source.length {
            end -= 1
            if end > start && source.character(at: end - 1) == 13 { end -= 1 }
        }
        guard start < end else { return }
        let range = NSRange(location: start, length: end - start)
        // Keep a quoted remote invocation together with its input delimiter.
        let header = source.lineRange(for: NSRange(location: end - 1, length: 0))
        if header.length > 64, let match = Self.remote.firstMatch(in: source as String, range: header) {
            let split = match.range(at: 1).location
            if split > start, split < end,
                let left = Range(NSRange(location: start, length: split - start - 1), in: original),
                let right = Range(NSRange(location: split, length: end - split), in: original)
            {
                append(AttributedString(original[left]), as: .shell)
                append(AttributedString(original[right]), as: .continuation)
                return
            }
        }
        guard let part = Range(range, in: original) else { return }
        var value = AttributedString(original[part])
        for split in breaks.reversed() where split >= start && split < end {
            if let space = Range(NSRange(location: split - start, length: 1), in: value) {
                value.replaceSubrange(space, with: AttributedString("\n   "))
            }
        }
        append(value, as: .shell)
    }

    private static let remote = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:\S*/)?ssh[ \t]+.*[ \t]('[^']+'|"[^"]+")[ \t]*<<-?"#)

    // Run only known local formatters with fixed arguments, isolated from project configuration.
    // Neither filenames nor command lines become executable arguments.
    private static func format(_ code: String, file: URL) -> String? {
        guard !Thread.isMainThread, code.utf8.count <= 65536 else { return nil }
        let tool: URL
        let arguments: [String]
        switch CodeSyntax.language(file) {
        case "python":
            guard let executable = Bundle.main.executableURL else { return nil }
            tool = executable.deletingLastPathComponent().appendingPathComponent("ruff")
            arguments = ["format", "--isolated", "--line-length", "64", "-"]
        case "swift":
            guard
                let path = [
                    "/Library/Developer/CommandLineTools/usr/bin/swift-format",
                    "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-format",
                ].first(where: FileManager.default.isExecutableFile)
            else { return nil }
            tool = URL(fileURLWithPath: path)
            arguments = ["format", "--configuration", #"{"lineLength":72,"indentation":{"spaces":4}}"#, "-"]
        default: return nil
        }
        guard
            let result = try? ToolRunner.run(
                tool.path, arguments, timeout: 0.35, limit: 131072, input: Data(code.utf8)),
            result.status == 0, let text = String(data: result.data, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }
}
