import SwiftUI

enum CodexSyntax {
    struct Block {
        let range: NSRange
        let file: URL
    }

    static func highlight(_ text: String, language: String) -> AttributedString {
        let file = URL(fileURLWithPath: "/snippet." + language)
        if CodeSyntax.language(file) == "bash" { return shell(text).value }
        return highlight(text, file: file)
    }

    static func highlight(_ text: String, file: URL) -> AttributedString {
        paint(text, spans: CodeSyntax.spans(text, file: file))
    }

    private static func paint(_ text: String, spans: [CodeSyntax.Span]) -> AttributedString {
        var result = AttributedString(text)
        for span in spans {
            guard let range = Range(span.range, in: result) else { continue }
            result[range].foregroundColor = Color(nsColor: span.tone.color)
        }
        return result
    }

    static func shell(_ text: String) -> (value: AttributedString, blocks: [Block], breaks: [Int]) {
        let spans = CodeSyntax.spans(text, file: URL(fileURLWithPath: "/command.sh"))
        var result = paint(text, spans: spans)
        let source = text as NSString
        var blocks = [Block]()
        var breaks = [Int]()
        for span in spans where span.tone == .op {
            guard span.range.location >= (blocks.last.map { NSMaxRange($0.range) } ?? 0) else { continue }
            if breaks.count < 64, ["|", "&&", "||"].contains(source.substring(with: span.range)) {
                let after = NSMaxRange(span.range)
                if after < source.length, source.character(at: after) == 32,
                    source.lineRange(for: span.range).length > 76
                {
                    breaks.append(after)
                }
                continue
            }
            guard let block = heredoc(in: source, operation: span.range),
                let target = Range(block.range, in: result)
            else { continue }
            let code = source.substring(with: block.range)
            result.replaceSubrange(target, with: highlight(code, file: block.file))
            blocks.append(block)
        }
        return (result, blocks, breaks)
    }

    // Start at a shell operator identified by Prism, never at a << inside a string.
    // Redirections may precede or follow the delimiter. The delimiter is arbitrary.
    private static let marker = try! NSRegularExpression(pattern: #"^[ \t]*(['"]?)([\w.-]+)\1(?=\s|>|$)"#)

    private static func heredoc(in text: NSString, operation: NSRange) -> Block? {
        let op = text.substring(with: operation)
        guard op == "<<" || op == "<<-" else { return nil }
        let header = text.lineRange(for: operation)
        let tail =
            text.substring(
                with: NSRange(
                    location: NSMaxRange(operation),
                    length: NSMaxRange(header) - NSMaxRange(operation))) as NSString
        guard let match = marker.firstMatch(in: tail as String, range: NSRange(location: 0, length: tail.length))
        else { return nil }
        let delimiter = tail.substring(with: match.range(at: 2))
        let prefix = text.substring(
            with: NSRange(location: header.location, length: operation.location - header.location))
        let command = prefix + " " + tail.substring(from: NSMaxRange(match.range))
        guard let file = inputFile(command) else { return nil }
        let begin = NSMaxRange(header)
        var index = begin
        while index < text.length {
            var end = 0, next = 0
            text.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: index, length: 0))
            var start = index
            if op == "<<-" { while start < end && text.character(at: start) == 9 { start += 1 } }
            if end - start == delimiter.utf16.count,
                text.substring(with: NSRange(location: start, length: end - start)) == delimiter
            {
                guard index > begin else { return nil }
                var limit = index - 1
                if limit > begin && text.character(at: limit - 1) == 13 { limit -= 1 }
                guard limit > begin else { return nil }
                return Block(range: NSRange(location: begin, length: limit - begin), file: file)
            }
            index = next
        }
        return nil
    }

    // Select a grammar from the actual output filename, without touching the file.
    private static func inputFile(_ command: String) -> URL? {
        let tokens = CodexActivity.shellTokens(command)
        let rest = command[tokens.end...].drop(while: \.isWhitespace)
        let program = String(command[..<tokens.end])
        if readsPython(program) { return URL(fileURLWithPath: "/stdin.py") }
        let words = invocation(program)
        guard let executable = words.first else { return nil }
        let name = (executable as NSString).lastPathComponent
        let destination: String?
        if name == "cat", rest.first == ">" {
            let path = String(rest.dropFirst(rest.hasPrefix(">>") ? 2 : 1))
            destination = CodexActivity.shellTokens(path).words.first
        } else if name == "tee" {
            destination = words.dropFirst().first { !$0.hasPrefix("-") }
        } else {
            return nil
        }
        guard let destination else { return nil }
        let path = destination.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
        guard let basename = path.split(separator: "/").last else { return nil }
        let file = URL(fileURLWithPath: "/" + basename, isDirectory: false)
        return CodeSyntax.language(file) == nil ? nil : file
    }

    private static func invocation(_ text: String) -> ArraySlice<String> {
        let tokens = CodexActivity.shellTokens(text)
        guard text[tokens.end...].allSatisfy(\.isWhitespace) else { return [] }
        let last = tokens.words.lastIndex { [";", "&&", "||", "|"].contains($0) }
        return tokens.words[((last ?? -1) + 1)...]
    }

    private static func readsPython(_ line: String) -> Bool {
        var words = invocation(line)
        func program() -> String? { words.first.map { ($0 as NSString).lastPathComponent } }
        func skipOptions(takingValue options: Set<String>) {
            words = words.dropFirst()
            while let flag = words.first, flag.hasPrefix("-") {
                words = words.dropFirst()
                if flag == "--" { break }
                if options.contains(flag) { words = words.dropFirst() }
            }
        }
        if program() == "ssh" {
            skipOptions(takingValue: [
                "-B", "-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l", "-m",
                "-O", "-o", "-P", "-p", "-Q", "-R", "-S", "-W", "-w",
            ])
            words = words.dropFirst()  // destination
            if words.count == 1, let remote = words.first, remote.count >= 2,
                remote.first == "'" || remote.first == "\"", remote.first == remote.last
            {
                words = invocation(String(remote.dropFirst().dropLast()))
            }
        }
        if program() == "sudo" {
            skipOptions(takingValue: ["-u", "--user", "-g", "--group", "-D", "--chdir", "-p", "--prompt"])
        }
        guard let name = program(), name.range(of: #"^python(?:\d+(?:\.\d+)*)?$"#, options: .regularExpression) != nil
        else { return false }
        for argument in words.dropFirst() {
            if argument == "-" { return true }
            // A script path, -c or -m changes the role of stdin to data.
            guard argument.range(of: #"^-[bBdEiIOPqRsSuvx]+$"#, options: .regularExpression) != nil else {
                return false
            }
        }
        return true
    }
}

// Hooks send only the filtered string. Prepare its display value on the receiving
// queue, before publishing a live event or returning a history snapshot.
struct CodexCommandText: Codable {
    let plain: String
    private(set) var layout: CodexCommandLayout?
    var styled: AttributedString? { layout?.original }

    func copyOriginal() {
        appClipboard.clearContents()
        appClipboard.setString(plain, forType: .string)
    }

    init(_ text: String) { plain = text }

    init(from decoder: Decoder) throws {
        plain = try decoder.singleValueContainer().decode(String.self)
        prepare()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(plain)
    }

    // A command can arrive as a start, a result and repeated history updates.
    // Match exact bytes so canonically equivalent Unicode keeps its own offsets.
    private final class Rendered {
        let value: CodexCommandLayout
        init(_ text: String) { value = CodexCommandLayout(text) }
    }

    private static let cache: NSCache<NSData, Rendered> = {
        let cache = NSCache<NSData, Rendered>()
        cache.countLimit = 256
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    mutating func prepare() {
        guard styled == nil else { return }
        let key = Data(plain.utf8) as NSData
        if let existing = Self.cache.object(forKey: key) {
            layout = existing.value
            return
        }
        let rendered = Rendered(plain)
        layout = rendered.value
        let cost = key.length * 4 + rendered.value.original.runs.count * 256
        Self.cache.setObject(rendered, forKey: key, cost: cost)
    }
}

struct CodexActivityText: View {
    let event: CodexEvent
    @ObservedObject var search: TranscriptFind
    let key: String

    var body: some View {
        Group {
            if let command = event.commandText {
                VStack(alignment: .leading, spacing: PaneTypography.lineSpacing) {
                    if let layout = command.layout, event.phase != .permission {
                        ForEach(layout.parts) { part in
                            search.text(part.value, id: key, offset: part.id)
                                .padding(.leading, part.style == .shell ? 0 : 23)
                                .overlay(alignment: .leading) {
                                    if part.style == .code {
                                        Rectangle().fill(Color.primary.opacity(0.23)).frame(width: 1)
                                    }
                                }
                                .padding(.vertical, part.style == .code ? 7 : 0)
                        }
                    } else {
                        search.text(command.styled ?? AttributedString(command.plain), id: key)
                    }
                }
                .contentShape(Rectangle())
                .contextMenu { Button("Copy Original Command") { command.copyOriginal() } }
            } else {
                search.text(AttributedString(event.displayText), id: key)
            }
        }
        .lineSpacing(PaneTypography.lineSpacing).fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}
