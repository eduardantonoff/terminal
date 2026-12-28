import Foundation

struct CodexPage<T: Decodable>: Decodable {
    let data: [T]
    let nextCursor: String?
}

struct CodexThread: Decodable {
    let id: String
    let name: String?
    let cwd: String
    let updatedAt: Double
    let parentThreadId: String?
    let ephemeral: Bool?

    static func recent(_ rows: [Self]) -> [Self] {
        var seen = Set<String>()
        return rows.filter {
            UUID(uuidString: $0.id) != nil && $0.parentThreadId == nil && $0.ephemeral != true
                && seen.insert($0.id).inserted
        }
    }

    var title: String {
        let line = (name ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return CodexEvent.label(line, fallback: "", limit: 180)
    }
}

struct CodexSavedTurn: Decodable, Identifiable {
    let id: String
    let status: String
    let startedAt: Double?
    let completedAt: Double?
    let durationMs: Int?
    let items: [CodexItem]

    var answer: String {
        items.last { $0.phase == "final_answer" }?.text
            ?? (status == "completed" ? items.last { $0.type == "agentMessage" && $0.phase == nil }?.text : nil) ?? ""
    }
}

struct CodexItemEntry: Decodable {
    let turnId: String
    let item: CodexItem
}

// Decode assistant messages and filtered commands, skipping prompts, reasoning and tool output.
struct CodexItem: Decodable {
    let type: String
    var id = ""
    var text = ""
    var phase: String?
    var command: CodexCommand?

    private enum CodingKeys: CodingKey { case type, id, text, phase, command, exitCode, durationMs, status }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        type = try fields.decode(String.self, forKey: .type)
        switch type {
        case "agentMessage":
            phase = try fields.decodeIfPresent(String.self, forKey: .phase)
            let value = try fields.decode(String.self, forKey: .text)
            text = CodexEvent.label(value, fallback: "", limit: phase == "commentary" ? 4096 : 131072)
        case "commandExecution":
            id = try fields.decode(String.self, forKey: .id)
            let raw = try fields.decode(String.self, forKey: .command)
            command = CodexCommand(
                id: id, raw: raw, status: try fields.decode(String.self, forKey: .status),
                exit: try fields.decodeIfPresent(Int.self, forKey: .exitCode),
                milliseconds: try fields.decodeIfPresent(Int.self, forKey: .durationMs))
        default: break
        }
    }
}

struct CodexCommand {
    let id: String
    let title: String
    var commandText: CodexCommandText?
    let kind: String
    let check: String?
    let status: String
    let exit: Int?
    let milliseconds: Int?

    init(id: String, raw: String, status: String, exit: Int?, milliseconds: Int?) {
        self.id = id
        self.status = status
        self.exit = exit
        self.milliseconds = milliseconds
        var command = raw
        // The App Server records the shell wrapper, hooks report its argument.
        for shell in ["/bin/zsh", "/bin/bash", "/bin/sh", "bash", "zsh", "sh"] {
            let prefix = shell + " -lc "
            if command.hasPrefix(prefix) {
                command.removeFirst(prefix.count)
                if command.count >= 2, command.first == "'", command.last == "'" {
                    command = String(command.dropFirst().dropLast())
                        .replacingOccurrences(of: #"'\''"#, with: "'")
                        .replacingOccurrences(of: #"'"'"'"#, with: "'")
                }
                break
            }
        }
        let activity = CodexActivity.describe("exec_command", input: ["cmd": command])
        commandText = CodexActivity.transcript(command).map(CodexCommandText.init)
        title = CodexEvent.label(activity.title, fallback: "Command", limit: 640)
        check = CodexEvent.verification(command)
        kind = check ?? activity.kind
    }
}

struct CodexSnapshot {
    let turn: String
    let progress: String
    let commands: [CodexCommand]

    init(turn: String, entries: [CodexItemEntry]) {
        self.turn = turn
        let items = entries.filter { $0.turnId == turn }.map(\.item)
        progress = items.first { $0.phase == "commentary" || $0.phase == "partial_answer" }?.text ?? ""
        var ids = Set<String>()
        commands = items.compactMap { item -> CodexCommand? in
            guard var command = item.command, !command.id.isEmpty, ids.insert(command.id).inserted else { return nil }
            command.commandText?.prepare()
            return command
        }.reversed()
    }
}
