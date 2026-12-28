import Foundation

/// Convert only recognized input fields to display text, in the hook process.
enum CodexActivity {
    typealias Object = [String: Any]

    static func object(_ value: Any?) -> Object {
        if let fields = value as? Object { return fields }
        guard let raw = value as? String,
            let fields = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object
        else { return [:] }
        return fields
    }

    static func command(_ name: String, input: Object) -> String? {
        switch name.lowercased().replacingOccurrences(of: "_", with: "") {
        case "bash", "execcommand", "shellcommand":
            return input["command"] as? String ?? input["cmd"] as? String
        default: return nil
        }
    }

    static func describe(_ name: String, input: Object) -> (kind: String, title: String) {
        if let command = command(name, input: input) {
            let title = shell(command)
            let kind: String
            switch title.split(separator: " ").first {
            case "rg", "grep", "find": kind = "Search files"
            case "cat", "head", "tail": kind = "Read"
            case "curl": kind = "HTTP request"
            case "pytest": kind = "Tests"
            default: kind = "Command"
            }
            return (kind, title)
        }
        switch name.lowercased().replacingOccurrences(of: "_", with: "") {
        case "webrun", "web.run", "websearch", "websearchpreview":
            let nested = object(input["arguments"] ?? input["input"] ?? input["action"])
            return ("Web", web(nested.isEmpty ? input : nested))
        case "writestdin":
            let waiting = (input["chars"] as? String ?? "").isEmpty
            let session = (input["session_id"] as? Int).map { " · session \($0)" } ?? ""
            return ("Terminal", (waiting ? "Waiting for output" : "Sending input") + session)
        case "updateplan":
            let steps = input["plan"] as? [Object] ?? []
            let done = steps.filter { $0["status"] as? String == "completed" }.count
            return ("Plan", steps.isEmpty ? "Update plan" : "\(done) of \(steps.count) steps complete")
        default:
            let mcp = name.hasPrefix("mcp__")
            let label = mcp ? String(name.dropFirst(5)).replacingOccurrences(of: "__", with: " / ") : name
            let path = (input["file_path"] ?? input["path"]) as? String
            let target = path.flatMap { $0.hasPrefix("http") ? destination($0) : safe($0) }
            return (mcp ? "MCP" : "Tool", label + (target.map { " · " + $0 } ?? ""))
        }
    }

    // Keep shell quoting, redirection and heredocs intact. Fall back to the
    // restricted summary for sensitive inputs, before crossing the socket.
    private static let sensitiveCommand = try! NSRegularExpression(
        pattern: [
            #"authorization|bearer\s|password|passwd|cookie|secret|api[_-]?key|token\b|private[_ -]?key"#,
            #"(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA)[\w-]{8,}"#,
            #"--(?:auth|key|header|data[\w-]*|user|prompt|body|input|content|form)\b"#,
            #"\bcurl\b[^\n]*\s(?:--json\b|-(?-i:[a-zA-Z]*[HbudF]))"#,
            #"\b(?:sshpass|security\s+add-\S+-password|docker\s+login)\b|\*\*\* Begin Patch"#,
            #"://[^\s'"]*[@?#]|/webhooks?/|/hooks/"#,
        ].joined(separator: "|"), options: .caseInsensitive)

    static func transcript(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        let text = CodexEvent.label(raw, fallback: "", limit: 131072)
        guard !text.isEmpty,
            sensitiveCommand.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
        else { return nil }
        return text
    }

    private static func web(_ input: Object) -> String {
        var actions = [String]()
        for (key, verb) in [
            ("search_query", "Search"), ("image_query", "Images"), ("literature_search_query", "Papers"),
            ("open", "Open"),
            ("find", "Find"), ("click", "Follow link"), ("screenshot", "View page"),
        ] {
            guard let value = input[key] else { continue }
            let items = value as? [Any] ?? [value]
            for item in items.prefix(4) {
                let fields = object(item)
                let reference = fields["ref_id"] as? String ?? fields["url"] as? String
                let page = (reference ?? item as? String).flatMap(destination)
                let query = (fields["q"] ?? fields["query"] ?? fields["pattern"] ?? item) as? String
                var parts = [verb]
                if let query, let text = safe(query), page != query { parts.append("“\(text)”") }
                if let page { parts.append(page) }
                if let line = fields["lineno"] as? Int { parts.append("line \(line)") }
                if let id = fields["id"] as? Int { parts.append("#\(id)") }
                if let domains = fields["domains"] as? [String] {
                    parts += domains.prefix(3).compactMap { destination("https://" + $0) }
                }
                actions.append(parts.joined(separator: " "))
            }
        }
        if !actions.isEmpty { return actions.joined(separator: "\n") }
        if let query = (input["query"] ?? input["q"]) as? String, let text = safe(query) { return "Search “\(text)”" }
        if let url = input["url"] as? String, let page = destination(url) { return "Open " + page }
        return "Web request · no public details"
    }

    // Neither URL credentials nor query strings, fragments or signed parameters
    // should travel to the app. Opaque Codex references are local to the tool.
    private static func destination(_ raw: String) -> String? {
        if raw.range(of: #"^turn\d+[A-Za-z]+\d+$"#, options: .regularExpression) != nil { return raw }
        guard let url = URLComponents(string: raw), ["http", "https"].contains(url.scheme),
            let host = url.host, host.contains(".") || host == "localhost", let domain = safe(host)
        else { return nil }
        return domain + (url.port.map { ":\($0)" } ?? "") + (safe(url.percentEncodedPath) ?? "")
    }

    private static func safe(_ value: String) -> String? {
        let sensitive =
            #"(?i)(?:authorization|bearer\s|password|passwd|cookie|secret|api[_-]?key|token[=: /]|/hooks/|/webhooks/|://|[A-Za-z0-9_-]{36,}|(?:sk-|gh[pousr]_|github_pat_|AKIA|xox[baprs]-)[\w-]+)"#
        guard value.utf8.count <= 512, value.range(of: sensitive, options: .regularExpression) == nil,
            !value.contains("$"), !value.contains("\u{60}")
        else { return nil }
        return value
    }

    // Tokenize without invoking a shell. Quoted ripgrep patterns and paths stay
    // together. Stop at unsupported syntax rather than guessing what it does.
    private static let token = try! NSRegularExpression(
        pattern: #"(?:"(?:\\.|[^"\\])*"|'[^']*'|\\.|[^\s"'\\;&|<>])++|&&|\|\||[;|]"#)

    static func shellTokens(_ line: String) -> (words: [String], end: String.Index) {
        var words = [String]()
        var offset = line.startIndex
        for match in token.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            guard let range = Range(match.range, in: line),
                line[offset..<range.lowerBound].allSatisfy(\.isWhitespace)
            else { break }
            words.append(String(line[range]))
            offset = range.upperBound
        }
        return (words, offset)
    }

    private static func shell(_ command: String) -> String {
        let line = String(command.prefix(4096).prefix { !$0.isNewline })
        let tokens = shellTokens(line)
        var result = [String]()
        var words = [String]()
        for word in tokens.words {
            if [";", "|", "||", "&&"].contains(word) {
                result.append(segment(words))
                result.append(word)
                words = []
            } else {
                words.append(word)
            }
        }
        let program = words.first.map { ($0 as NSString).lastPathComponent }
        if let program, ["python", "python3"].contains(program), command.contains("<<") || words.contains("-c") {
            result.append(python(program, source: String(command.prefix(8192))))
        } else {
            if !words.isEmpty { result.append(segment(words)) }
            if tokens.end < line.endIndex || command.count > line.count { result.append("…") }
        }
        return result.isEmpty ? "Shell command" : result.joined(separator: " ")
    }

    private static func segment(_ words: [String]) -> String {
        guard let first = words.first else { return "Shell command" }
        let program = (first as NSString).lastPathComponent
        let args = words.dropFirst()
        if program == "curl" {
            let pages = args.compactMap { destination($0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))) }
            let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"]
            var shown = ["curl"]
            for flag in args {
                if flag.range(of: #"^-[fsSILvki]+$"#, options: .regularExpression) != nil
                    || ["--silent", "--location", "--fail", "--head"].contains(flag)
                {
                    shown.append(flag)
                }
                if methods.contains(flag) { shown += ["-X", flag] }
            }
            shown += pages.isEmpty ? ["[destination hidden]"] : pages
            return shown.joined(separator: " ")
        }
        let known =
            "git pytest python python3 swift swiftc swift-format xcrun xcodebuild uv npm pnpm yarn cargo go docker make ls cat find rg grep sed head tail cd pwd wc build.sh"
        guard known.split(separator: " ").contains(Substring(program)) else {
            return safe(program).flatMap { $0.range(of: #"^[\w.-]+$"#, options: .regularExpression) != nil ? $0 : nil }
                .map { args.isEmpty ? $0 : $0 + " · arguments hidden" } ?? "Shell command"
        }
        let forbidden = [
            "-H", "-c", "-e", "--env", "--data", "--header", "--message", "--user",
            "--auth", "--key", "--password", "--token", "--prompt", "--body", "--input", "--content",
        ]
        var shown = [program]
        for word in args {
            let search = ["rg", "grep"].contains(program)
            if safe(word) == nil || (!search && word.contains("="))
                || (forbidden.contains(word) && !(search && ["-e", "-H", "-c"].contains(word)))
                || (program == "git" && (word.hasPrefix("-m") || word == "-F"))
                || (program == "docker" && word == "-p")
            {
                shown.append("[hidden]")
                break
            }
            shown.append(word)
        }
        return shown.joined(separator: " ")
    }

    private static func python(_ program: String, source: String) -> String {
        let pattern =
            #"(?m)(?:^|[;'"])\s*(?:from|import)\s+([a-zA-Z_][\w.]{0,40})|['"]([\w./-]+\.(?:swift|py|js|json|md|toml|csv|yaml|txt))['"]"#
        let expression = try! NSRegularExpression(pattern: pattern)
        var targets = [String]()
        for match in expression.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            let file = match.range(at: 2).location != NSNotFound
            guard let range = Range(match.range(at: file ? 2 : 1), in: source),
                let text = safe(String(source[range]))
            else { continue }
            let label = file ? text : "import " + text
            if !targets.contains(label) { targets.append(label) }
            if targets.count == 5 { break }
        }
        return ([program + " · inline script"] + targets).joined(separator: " · ")
    }
}
