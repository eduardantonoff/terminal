import Foundation

// The hook process is the privacy boundary. Only final answers and filtered activity cross
// into the UI. Never forward a prompt, a patch body, or arbitrary tool output.
struct CodexEvent: Codable {
    enum Phase: String, Codable {
        case start = "UserPromptSubmit"
        case permission = "PermissionRequest"
        case before = "PreToolUse"
        case after = "PostToolUse"
        case stop = "Stop"
        case interrupt = "Interrupt"
    }

    let session: String
    let project: String
    let turn: String
    let phase: Phase
    let time: Date
    var call = ""
    var kind = ""
    var title = ""
    var commandText: CodexCommandText?
    var displayText: String { commandText?.plain ?? title }
    var detail = ""
    var failed = false
    var directory = ""
    var answer = ""
    var edits = [CodexEdit]()
    var check: String?
    var exitCode: Int?

    var result: String {
        if failed { return detail.isEmpty ? "Failed" : "Failed · " + detail }
        if !detail.isEmpty { return detail }
        return exitCode == 0 ? "Passed" : "No exit status"
    }

    private typealias Object = [String: Any]

    init?(_ data: Data, time: Date = Date()) {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? Object,
            let raw = payload["hook_event_name"] as? String, let phase = Phase(rawValue: raw),
            let session = payload["session_id"] as? String, (1...128).contains(session.utf8.count),
            let turn = payload["turn_id"] as? String, (1...128).contains(turn.utf8.count)
        else { return nil }
        self.phase = phase
        self.session = session
        self.turn = turn
        self.time = time
        let cwd = payload["cwd"] as? String ?? ""
        directory = cwd.hasPrefix("/") ? cwd : ""
        if phase == .stop, let text = payload["last_assistant_message"] as? String {
            answer = Self.label(text.trimmingCharacters(in: .whitespacesAndNewlines), fallback: "", limit: 131072)
        }
        project = Self.label((cwd as NSString).lastPathComponent, fallback: "Workspace")
        guard phase == .before || phase == .after || phase == .permission else { return }
        guard let tool = payload["tool_name"] as? String else { return nil }
        if phase != .permission {
            guard let id = payload["tool_use_id"] as? String, (1...180).contains(id.utf8.count) else { return nil }
            call = id
        }
        let input = CodexActivity.object(payload["tool_input"])
        let rawResponse = payload["tool_response"] as? String ?? ""
        var response = payload["tool_response"] as? Object
        if rawResponse.hasPrefix("{") {
            response = try? JSONSerialization.jsonObject(with: Data(rawResponse.utf8)) as? Object
        }
        let output = response?["output"] as? String ?? response?["stdout"] as? String ?? rawResponse
        if tool == "apply_patch" {
            let command = input["command"] as? String ?? input["input"] as? String ?? ""
            kind = "Edit"
            edits = CodexEdit.parse(command, cwd: cwd)
            title = Self.label(edits.first?.path ?? "", fallback: "Patch")
            if edits.count > 1 { title += " +\(edits.count - 1) more" }
            if !edits.isEmpty {
                detail = "+\(edits.reduce(0) { $0 + $1.added })  −\(edits.reduce(0) { $0 + $1.removed })"
            }
        } else {
            let activity = CodexActivity.describe(tool, input: input)
            kind = activity.kind
            title = Self.label(activity.title, fallback: "Tool call", limit: 640)
            if let command = CodexActivity.command(tool, input: input) {
                commandText = CodexActivity.transcript(command).map(CodexCommandText.init)
                if phase == .after { detail = Self.summary(output) }
                check = Self.verification(command)
                if let check { kind = check }
            }
        }
        if phase == .after {
            let metadata = response?["metadata"] as? Object
            var code = response?["exit_code"] as? Int ?? metadata?["exit_code"] as? Int
            if code == nil, rawResponse.hasPrefix("Process exited with code ") {
                code = Int(
                    rawResponse.dropFirst("Process exited with code ".count).prefix(while: { $0.isNumber || $0 == "-" })
                )
            }
            if code == nil, rawResponse.hasPrefix("Exit code: ") {
                code = Int(rawResponse.dropFirst(11).prefix(while: { $0.isNumber || $0 == "-" }))
            }
            exitCode = code
            if let code, code != 0 {
                failed = true
                detail = detail.isEmpty || kind == "Edit" ? "Exit \(code)" : "Exit \(code) · \(detail)"
            } else if response?["isError"] as? Bool == true || response?["success"] as? Bool == false {
                failed = true
                detail = "Tool error"
            }
        }
    }

    init(command: CodexCommand, session: CodexSession) {
        self.session = session.id
        project = session.project
        directory = session.directory
        turn = session.turn
        time = session.updated
        phase = command.status == "inProgress" ? .before : .after
        call = command.id
        kind = command.kind
        title = command.title
        commandText = command.commandText
        check = command.check
        exitCode = command.exit
        failed = command.status == "failed" || command.status == "declined" || (exitCode ?? 0) != 0
        if failed { detail = exitCode.map { "Exit \($0)" } ?? (command.status == "declined" ? "Declined" : "") }
    }

    static func verification(_ command: String) -> String? {
        // The exit status of a pipeline or command list may belong to a different command.
        guard command.rangeOfCharacter(from: CharacterSet(charactersIn: ";|&\n")) == nil else { return nil }
        let prefix = #"^\s*(?:(?:uv run|poetry run|npx|python3? -m|xcrun)\s+)?"#
        for (name, pattern) in [
            (
                "Tests",
                #"pytest|unittest|(?:swift|cargo|go|npm|pnpm|yarn|bun|xcodebuild) test|node --test|\.build/test/shell-check"#
            ),
            ("Build", #"\./build\.sh|(?:swift|cargo|go|xcodebuild) build|(?:npm|pnpm|yarn) (?:run )?build"#),
            ("Lint", #"ruff check|eslint|swiftlint|swift-format lint|cargo clippy|(?:npm|pnpm|yarn) (?:run )?lint"#),
        ] where command.range(of: prefix + "(?:" + pattern + #")(?:\s|$)"#, options: .regularExpression) != nil {
            return name
        }
        return nil
    }

    static func label(_ value: String, fallback: String, limit: Int = 80) -> String {
        let clean = value.unicodeScalars.prefix(limit).filter {
            ($0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0)) && !$0.properties.isBidiControl
        }
        guard !clean.isEmpty else { return fallback }
        return String(String.UnicodeScalarView(clean)) + (value.unicodeScalars.count > limit ? "…" : "")
    }

    private static func summary(_ output: String) -> String {
        let end = String(output.suffix(2048))
        for pattern in [
            #"\b\d+ files? changed(?:, \d+ insertions?\(\+\))?(?:, \d+ deletions?\(-\))?"#,
            #"\b\d+ (?:passed|failed|skipped)(?:, \d+ (?:passed|failed|skipped))*(?: in [0-9.]+s)?"#,
            #"\bExecuted \d+ tests?, with \d+ failures?"#,
        ] {
            if let range = end.range(of: pattern, options: .regularExpression) {
                return String(end[range].prefix(110))
            }
        }
        return ""
    }
}
