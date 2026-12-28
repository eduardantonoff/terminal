import AppKit
import JavaScriptCore

enum CodeSyntax {
    enum Tone: String, CaseIterable {
        case keyword, function, string, number, type, decorator, comment, plain
        case op = "operator"

        // Saturn reads the same palette. Resolve the colors once for both native views.
        private static let solar: [Tone: NSColor] = {
            guard let url = Bundle.main.url(forResource: "solar", withExtension: "json"),
                let data = try? Data(contentsOf: url),
                let values = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            var colors = [Tone: NSColor]()
            for tone in allCases {
                guard let hex = values[tone.rawValue], hex.count == 7, hex.first == "#",
                    let rgb = Int(hex.dropFirst(), radix: 16)
                else { continue }
                colors[tone] = NSColor(
                    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
            }
            return colors
        }()

        var color: NSColor { Self.solar[self] ?? inkColor }
    }

    struct Span {
        let range: NSRange
        let tone: Tone

        func apply(to text: NSMutableAttributedString, keywordFont: NSFont) {
            text.addAttribute(.foregroundColor, value: tone.color, range: range)
            if tone == .keyword { text.addAttribute(.font, value: keywordFont, range: range) }
        }
    }

    // Capture enclosing strings first. Interpolations restore normal expression coloring.
    private static let rules = """
        (string) @string
        (interpolation) @plain
        (escape_sequence) @op
        (comment) @comment
        [(integer) (float) (true) (false) (none)] @number
        ["as" "assert" "async" "await" "break" "class" "continue" "def" "del" "elif" "else"
         "except" "finally" "for" "from" "global" "if" "import" "lambda" "nonlocal" "pass"
         "raise" "return" "try" "while" "with" "yield" "match" "case" "and" "in" "is" "not" "or"] @keyword
        ["+" "-" "*" "/" "**" "//" "%" "@" "=" "+=" "-=" "*=" "/=" "**=" "//=" "%=" "->"
         "==" "!=" "<" ">" "<=" ">=" ":=" "|" "&" "^" "~" "<<" ">>" "|=" "&=" "^=" "<<=" ">>=" "@="] @op
        (function_definition name: (identifier) @function)
        (class_definition name: (identifier) @type)
        (type (identifier) @type)
        (call function: (identifier) @function)
        (call function: (attribute attribute: (identifier) @function))
        (decorator "@" @decorator)
        (decorator (identifier) @decorator)
        (decorator (attribute) @decorator)
        (decorator (call function: (_) @decorator))
        """

    static func highlight(
        _ source: String, file: URL, rows: inout [DiffRow], side: WritableKeyPath<DiffRow, DiffRow.Line?>
    ) {
        // UTF-16 byte columns map directly to AppKit ranges after expanding tabs as in DiffRow.
        let input = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    ")
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false)
        var visible = [Int: Int]()
        for index in rows.indices {
            guard let line = rows[index][keyPath: side], lines.indices.contains(line.number - 1),
                lines[line.number - 1].utf16.elementsEqual(line.text.utf16)
            else { continue }
            visible[line.number - 1] = index
        }
        guard !visible.isEmpty else { return }
        var starts = [0]
        for (i, unit) in input.utf16.enumerated() where unit == 10 { starts.append(i + 1) }
        var row = 0
        for span in spans(input, file: file) {
            while row + 1 < starts.count && starts[row + 1] <= span.range.location { row += 1 }
            var i = row
            while i < starts.count && starts[i] < NSMaxRange(span.range) {
                defer { i += 1 }
                guard let index = visible[i] else { continue }
                let part = NSIntersectionRange(span.range, NSRange(location: starts[i], length: lines[i].utf16.count))
                if part.length > 0 {
                    let range = NSRange(location: part.location - starts[i], length: part.length)
                    rows[index][keyPath: side]?.spans.append(Span(range: range, tone: span.tone))
                }
            }
        }
    }

    static func language(_ file: URL) -> String? {
        let name = file.lastPathComponent.lowercased()
        if name.hasPrefix("dockerfile") || name == "containerfile" { return "docker" }
        if name.hasPrefix(".env") { return "bash" }
        let key = file.pathExtension.isEmpty ? name : file.pathExtension.lowercased()
        return aliases[key] ?? (languages.contains(key) ? key : nil)
    }

    private static let aliases = [
        "py": "python", "pyi": "python", "pyw": "python", "js": "javascript", "cjs": "javascript",
        "mjs": "javascript", "ts": "typescript", "mts": "typescript", "cts": "typescript", "rs": "rust",
        "html": "markup", "xml": "markup", "svg": "markup", "vue": "markup", "svelte": "markup",
        "sh": "bash", "shell": "bash", "zsh": "bash", ".zshrc": "bash", ".bashrc": "bash",
        "yml": "yaml", "md": "markdown",
        "mdx": "markdown", "rb": "ruby", "kt": "kotlin", "kts": "kotlin", "h": "c", "hpp": "cpp",
        "cc": "cpp", "cxx": "cpp", "cs": "csharp", "m": "objectivec", "tf": "hcl", "tfvars": "hcl",
        "proto": "protobuf", "ps1": "powershell", "gql": "graphql", "pl": "perl", "jl": "julia",
        "ex": "elixir", "exs": "elixir", "erl": "erlang", "hs": "haskell", "clj": "clojure",
        "tex": "latex", "sol": "solidity", "bat": "batch", "cmd": "batch", ".gitignore": "ignore",
        ".dockerignore": "ignore", "patch": "diff", "service": "systemd", "mk": "makefile",
        "jsonc": "json5", "cfg": "ini", "wat": "wasm",
    ]
    private static let languages = Set(
        """
        swift python javascript typescript jsx tsx css bash sql yaml toml json json5 docker makefile ini markdown
        c cpp go rust java kotlin scala ruby php lua dart r graphql nginx scss sass less diff hcl groovy
        gradle vim zig csv apacheconf cmake properties log
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    // Keep the bundled grammar VM isolated from app objects and serialize its callers.
    private static let queue = DispatchQueue(label: "lumen.grammars")
    static func preloadGrammars() {
        queue.async { _ = context }
    }

    private static let context: JSContext? = {
        guard let url = Bundle.main.url(forResource: "grammars", withExtension: "js"),
            let script = try? String(contentsOf: url, encoding: .utf8), let vm = JSContext()
        else { return nil }
        vm.evaluateScript(script)
        return vm.exception == nil ? vm : nil
    }()
    private static let tones: [Tone] = [
        .plain, .comment, .keyword, .function, .string, .number, .type, .decorator, .op,
    ]
    static func spans(_ input: String, file: URL) -> [Span] {
        guard let language = language(file) else { return [] }
        if language != "python" {
            // Limit regex grammars on large generated and minified files.
            let length = input.utf16.count
            guard length <= 262144, !input.utf16.split(separator: 10).contains(where: { $0.count > 8192 }) else {
                return []
            }
            return queue.sync {
                guard let vm = context else { return [] }
                vm.exception = nil
                guard
                    let values = vm.objectForKeyedSubscript("sourceTokens")?.call(withArguments: [language, input])?
                        .toArray() as? [Int],
                    values.count.isMultiple(of: 3)
                else { return [] }
                return stride(from: 0, to: values.count, by: 3).compactMap { i in
                    let range = NSRange(location: values[i], length: values[i + 1])
                    guard NSMaxRange(range) <= length, tones.indices.contains(values[i + 2]) else { return nil }
                    return Span(range: range, tone: tones[values[i + 2]])
                }
            }
        }
        var result = [Span]()
        captures(in: input) { node, tone in
            let start = Int(ts_node_start_byte(node) / 2)
            let end = Int(ts_node_end_byte(node) / 2)
            result.append(Span(range: NSRange(location: start, length: end - start), tone: tone))
        }
        return result
    }

    // TSQuery is immutable. Each caller owns its parser, tree and query cursor.
    private static let highlightQuery: (OpaquePointer, [Tone])? = {
        var offset: UInt32 = 0
        var error = TSQueryErrorNone
        guard let query = ts_query_new(tree_sitter_python(), rules, UInt32(rules.utf8.count), &offset, &error) else {
            assertionFailure("Python query error at byte \(offset)")
            return nil
        }
        let tones = (0..<ts_query_capture_count(query)).map { index -> Tone in
            var length: UInt32 = 0
            let name = String(cString: ts_query_capture_name_for_id(query, index, &length))
            switch name {
            case "keyword": return .keyword
            case "function": return .function
            case "type": return .type
            case "string": return .string
            case "number": return .number
            case "decorator": return .decorator
            case "comment": return .comment
            case "op": return .op
            default: return .plain
            }
        }
        return (query, tones)
    }()

    private static func captures(in source: String, visit: (TSNode, Tone) -> Void) {
        guard !source.isEmpty, let (query, tones) = highlightQuery, let parser = ts_parser_new() else { return }
        defer { ts_parser_delete(parser) }
        guard ts_parser_set_language(parser, tree_sitter_python()) else { return }
        let parsed = Array(source.utf16).withUnsafeBytes { bytes in
            ts_parser_parse_string_encoding(
                parser, nil, bytes.bindMemory(to: CChar.self).baseAddress,
                UInt32(bytes.count), TSInputEncodingUTF16LE)
        }
        guard let tree = parsed else { return }
        defer { ts_tree_delete(tree) }
        let string = source as NSString
        guard let cursor = ts_query_cursor_new() else { return }
        defer { ts_query_cursor_delete(cursor) }
        ts_query_cursor_exec(cursor, query, ts_tree_root_node(tree))
        var match = TSQueryMatch()
        var capture: UInt32 = 0
        while ts_query_cursor_next_capture(cursor, &match, &capture) {
            let item = match.captures[Int(capture)]
            var tone = tones[Int(item.index)]
            let start = Int(ts_node_start_byte(item.node) / 2)
            if tone == .function, start < string.length, (65...90).contains(string.character(at: start)) {
                tone = .type
            }
            visit(item.node, tone)
        }
    }
}
