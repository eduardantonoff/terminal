import Foundation
import Combine

struct CodexSession: Identifiable {
    struct Call: Identifiable {
        var event: CodexEvent
        var start: Date?
        var milliseconds: Int?
        var id: String { event.call }
        var pending: Bool { event.phase == .before }
        var duration: String {
            if let ms = milliseconds, ms >= 0, !pending {
                return ms == 0 ? "<1ms" : ms < 1000 ? "\(ms)ms" : String(format: "%.1fs", Double(ms) / 1000)
            }
            guard let start, !pending else { return "" }
            let seconds = event.time.timeIntervalSince(start)
            return seconds < 0.1 ? "<0.1s" : String(format: "%.1fs", seconds)
        }
    }

    let id: String
    var project: String
    var turn: String
    var updated: Date
    var directory: String
    var started: Date?
    var ended: Date?
    var answer = ""
    var unread = false
    var title = ""
    var savedStatus: String?
    var progress = ""
    private var requests = [CodexEvent]()
    var approval: CodexEvent? { requests.last }
    var threadURL: URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/" + id)
    }
    var changes: [CodexEdit] {
        var totals = [String: CodexEdit]()
        for call in calls where !call.pending && !call.event.failed {
            for edit in call.event.edits {
                var total = totals[edit.path] ?? CodexEdit(path: edit.path)
                total.deleted = edit.deleted
                total.added += edit.added
                total.removed += edit.removed
                totals[edit.path] = total
            }
        }
        return totals.values.sorted { $0.path < $1.path }
    }
    var duration: String? {
        guard let started, let ended, ended >= started else { return nil }
        let seconds = Int(ended.timeIntervalSince(started))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }
    var end: CodexEvent.Phase?
    var calls = [Call]()
    private var previousTurns = [String]()
    var running: Bool { end == nil }
    var active: Int { running ? calls.filter(\.pending).count : 0 }
    var status: String {
        if turn.isEmpty { return "Recent" }
        if approval != nil { return "Approval requested" }
        if end == .interrupt { return "Interrupted" }
        if end == .stop { return "Finished" }
        return "Working"
    }
    var subtitle: String {
        if !title.isEmpty { return title }
        if turn.isEmpty { return "Codex conversation" }
        if let approval { return approval.title }
        if !answer.isEmpty {
            let line = String(answer.prefix(160)).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return String((try? AttributedString(markdown: line))?.characters ?? AttributedString(line).characters)
        }
        guard let last = (running ? calls.last(where: \.pending) : nil) ?? calls.last else {
            return "No tool calls"
        }
        let e = last.event
        if !running, !last.pending, !e.detail.isEmpty { return e.detail }
        return e.kind == "Edit" ? "Edit · " + e.title : e.title
    }

    init(_ thread: CodexThread) {
        id = thread.id
        turn = ""
        directory = thread.cwd
        project = CodexEvent.label((directory as NSString).lastPathComponent, fallback: "Workspace")
        title = thread.title
        updated = Date(timeIntervalSince1970: thread.updatedAt)
        end = .stop
    }

    func recorded(_ saved: CodexSavedTurn) -> Self {
        var copy = self
        copy.turn = saved.id
        copy.savedStatus = saved.status
        copy.calls = []
        copy.requests = []
        copy.end = .stop
        copy.started = saved.startedAt.map(Date.init(timeIntervalSince1970:))
        copy.ended = saved.completedAt.map(Date.init(timeIntervalSince1970:))
        if let ms = saved.durationMs, let start = copy.started {
            copy.ended = start.addingTimeInterval(Double(ms) / 1000)
        }
        copy.progress = ""
        copy.answer = saved.answer
        copy.unread = false
        return copy
    }

    // Never derive live state from the status of a thread owned by another client.
    mutating func enrich(_ snapshot: CodexSnapshot) {
        guard snapshot.turn == turn else { return }
        if running || (savedStatus != nil && answer.isEmpty) { progress = snapshot.progress }
        for command in snapshot.commands {
            if let i = calls.firstIndex(where: { $0.id == command.id }) {
                guard command.status != "inProgress" else { continue }
                var result = CodexEvent(command: command, session: self)
                let old = calls[i].event
                if result.exitCode == nil, old.exitCode != nil || old.failed { result = old }
                if !result.failed, !old.failed { result.detail = old.detail }
                result.title = old.title
                result.commandText = old.commandText ?? command.commandText
                result.check = old.check ?? result.check
                calls[i].event = result
                calls[i].milliseconds = command.milliseconds
            } else if savedStatus != nil {
                calls.append(
                    Call(event: CodexEvent(command: command, session: self), milliseconds: command.milliseconds))
            }
        }
    }

    init(_ event: CodexEvent) {
        directory = event.directory
        id = event.session
        turn = event.turn
        project = event.project
        updated = event.time
    }

    // Async hooks can arrive in reverse order. A late start may fill in timing,
    // but it must never reopen a completed call or resurrect an older turn.
    mutating func apply(_ event: CodexEvent) {
        if turn != event.turn {
            guard !previousTurns.contains(event.turn), event.time >= updated else { return }
            previousTurns = Array(previousTurns.suffix(7)) + [turn]
            turn = event.turn
            calls.removeAll(keepingCapacity: true)
            end = nil
            directory = event.directory
            started = nil
            ended = nil
            answer = ""
            unread = false
            progress = ""
            requests.removeAll()
        }
        if !event.directory.isEmpty { directory = event.directory; project = event.project }
        updated = max(updated, event.time)
        switch event.phase {
        case .start: started = event.time
        case .permission:
            guard running,
                !calls.contains(where: {
                    !$0.pending && $0.event.title == event.title && $0.event.time >= event.time
                })
            else { return }
            requests.removeAll { $0.title == event.title }
            requests.append(event)
            requests = Array(requests.suffix(16))
        case .stop, .interrupt:
            guard running else { return }
            end = event.phase
            ended = event.time
            answer = event.answer
            unread = event.phase == .stop && !answer.isEmpty
            requests.removeAll()
        case .before, .after:
            if event.phase == .after { requests.removeAll { $0.title == event.title && $0.time <= event.time } }
            let start = event.phase == .before ? event.time : nil
            if let index = calls.firstIndex(where: { $0.id == event.call }) {
                if start != nil && calls[index].start == nil { calls[index].start = start }
                if event.phase == .after {
                    var result = event
                    if result.commandText == nil { result.commandText = calls[index].event.commandText }
                    if result.edits.isEmpty { result.edits = calls[index].event.edits }
                    calls[index].event = result
                } else if calls[index].event.commandText == nil {
                    calls[index].event.commandText = event.commandText
                }
            } else {
                calls.append(Call(event: event, start: start))
                if calls.count > 100 { calls.remove(at: calls.firstIndex { !$0.pending } ?? 0) }
            }
        }
    }
}

@MainActor
final class CodexMonitor: ObservableObject {
    static let shared = CodexMonitor()
    @Published private(set) var sessions = [CodexSession]()
    @Published private(set) var unavailable = false
    private var listener: DispatchSourceRead?
    @Published private var recent = [CodexThread]()
    private var refresh: Task<Void, Never>?

    var unreadCount: Int { sessions.filter(\.unread).count }

    func markRead(session: String, turn: String) {
        guard let index = sessions.firstIndex(where: { $0.id == session && $0.turn == turn && $0.unread }) else {
            return
        }
        sessions[index].unread = false
    }

    var sidebar: [CodexSession] {
        var byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        for thread in recent {
            if byID[thread.id] == nil {
                byID[thread.id] = CodexSession(thread)
            } else {
                byID[thread.id]?.title = thread.title
            }
        }
        return byID.values.sorted { lhs, rhs in
            lhs.updated == rhs.updated ? lhs.id < rhs.id : lhs.updated > rhs.updated
        }
    }

    private func refreshTitles() {
        guard !testing, refresh == nil else { return }
        refresh = Task {
            defer { refresh = nil }
            try? await Task.sleep(nanoseconds: 600_000_000)
            if let threads = try? await CodexServer.shared.recent() { recent = threads }
        }
    }

    // Background sessions can emit a start or an end in isolation. Keep at
    // most one hook per unseen turn until it has something to display.
    private var unmatched = [CodexEvent]()

    func start() {
        guard listener == nil else { return }
        CodeSyntax.preloadGrammars()
        listener = CodexChannel.listen { [weak self] event in self?.receive(event) }
        unavailable = listener == nil
        refreshTitles()
    }

    private func remember(_ event: CodexEvent) {
        unmatched.append(event)
        if unmatched.count > 32 { unmatched.removeFirst() }
    }

    func receive(_ event: CodexEvent) {
        var next = sessions
        let index = next.firstIndex { $0.id == event.session }
        let visible = index.map { next[$0].turn == event.turn } ?? false
        var session = index.map { next[$0] } ?? CodexSession(event)
        if visible {
            if event.phase == .stop || event.phase == .interrupt {
                guard session.running else { return }
                if session.calls.isEmpty && event.answer.isEmpty, let index {
                    // A permission request can end without a tool result.
                    next.remove(at: index)
                    sessions = next
                    remember(event)
                    return
                }
            }
            session.apply(event)
        } else {
            let pending = unmatched.firstIndex { $0.session == event.session && $0.turn == event.turn }
            let pair = [pending.map { unmatched.remove(at: $0) }, event].compactMap { $0 }
            let start = pair.first { $0.phase == .start }
            let end = pair.first { $0.phase == .stop || $0.phase == .interrupt }
            switch event.phase {
            case .start, .stop, .interrupt:
                // A real question can finish without calling any tools.
                guard let start, let end, !end.answer.isEmpty else {
                    remember(end ?? event)
                    return
                }
                session.apply(start)
                session.apply(end)
            case .permission where end != nil:
                // A delayed request cannot put a completed task back into approval.
                if let end { remember(end) }
                return
            case .permission, .before, .after:
                if let start { session.apply(start) }
                session.apply(event)
                if let end { session.apply(end) }
            }
            guard session.turn == event.turn else { return }
        }
        if let index { next.remove(at: index) }
        // Background hooks can arrive late. Sort by activity time, not delivery order.
        let position = next.firstIndex { $0.updated <= session.updated } ?? next.endIndex
        next.insert(session, at: position)
        if next.count > 12 { next.remove(at: next.lastIndex { !$0.running } ?? next.count - 1) }
        sessions = next
        if !visible || !session.running { refreshTitles() }
    }
}
