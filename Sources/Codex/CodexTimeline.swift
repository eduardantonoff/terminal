import Foundation

// Render the page before insertion so its height doesn't change as Markdown arrives.
struct CodexReply: Identifiable {
    let session: CodexSession
    let blocks: [CodexBlock]
    let rows: [TranscriptFind.Row]
    var id: String { session.turn }

    init(_ session: CodexSession) {
        self.session = session
        blocks = CodexBlock.render(session.answer, prefix: session.turn + ":")
        rows = blocks.flatMap(\.searchRows)
    }
}

struct CodexTimeline {
    private(set) var replies = [CodexReply]()
    private(set) var next: String?
    private(set) var loaded = false
    var loading = false
    var unavailable = false

    mutating func prepend(_ page: [CodexReply], nextCursor: String?) {
        var known = Set(replies.map(\.id))
        let older = page.filter { !$0.id.isEmpty && known.insert($0.id).inserted }
        replies.insert(contentsOf: older.reversed(), at: 0)
        next = nextCursor == next ? nil : nextCursor
        loaded = true
        unavailable = false
    }

    mutating func remember(_ reply: CodexReply) {
        guard !reply.id.isEmpty, !replies.contains(where: { $0.id == reply.id }) else { return }
        replies.append(reply)
    }

    func latest(_ source: CodexSession) -> CodexSession {
        source.turn.isEmpty ? replies.last?.session ?? source : source
    }
}
