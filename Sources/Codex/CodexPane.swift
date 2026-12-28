import SwiftUI

@MainActor
final class CodexSelection: ObservableObject {
    weak var console: Console?
    @Published var selected: String?
    var visibleReply: (id: String, turn: String)? {
        didSet { markVisibleReplyRead() }
    }

    func markVisibleReplyRead() {
        guard let visibleReply, selected == visibleReply.id,
            let pane = console?.previewView as? CodexPane, !pane.isHiddenOrHasHiddenAncestor,
            pane.window?.isKeyWindow == true || testing
        else { return }
        CodexMonitor.shared.markRead(session: visibleReply.id, turn: visibleReply.turn)
    }

    init(console: Console) { self.console = console }

    func open(_ session: CodexSession) {
        guard let console, !console.tabs.isEmpty else { return }
        if selected == session.id { close(); return }
        console.picker?.dismiss(restore: false)
        console.closeFind()
        console.closePreview(focus: false)
        selected = session.id
        let pane = CodexPane(rootView: CodexTranscript(selection: self, id: session.id))
        pane.sizingOptions = []
        console.presentPreview(pane, fade: false)
    }

    func close() {
        if console?.previewView is CodexPane { console?.closePreview() }
    }
}

final class CodexPane: NSHostingView<CodexTranscript>, TranscriptPane {
    var search: TranscriptFind { rootView.search }
    override var acceptsFirstResponder: Bool { true }
    var focusTarget: NSView { self }
    func willClose() {
        rootView.selection.visibleReply = nil
        rootView.selection.selected = nil
    }
}

struct CodexSidebar: View {
    @ObservedObject var selection: CodexSelection
    let maxHeight: CGFloat
    @ObservedObject private var monitor = CodexMonitor.shared
    @State private var rows = RecentRows()

    var body: some View {
        let sessions = monitor.sidebar
        VStack(alignment: .leading, spacing: SidebarHeading.gap) {
            let unread = monitor.unreadCount
            SidebarHeading(
                title: "CODEX", value: unread > 0 ? String(unread) : nil,
                valueLabel: "\(unread) unread conversations")
            if sessions.isEmpty {
                Text(monitor.unavailable ? "Listener unavailable" : "Waiting for activity…")
                    .opacity(0.7).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SidebarHeading.inset).frame(height: 24)
                    .help("Review lumen hooks in Codex Settings → Hooks, then start a new task.")
            } else {
                SidebarRows(
                    rows: $rows, count: sessions.count,
                    maxHeight: maxHeight - SidebarHeading.height - SidebarHeading.gap
                ) {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(rows.visible(sessions)) { session in
                                row(session).frame(height: RecentRows.rowHeight)
                            }
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain).font(Font(SidebarStyle.font)).foregroundColor(Color(nsColor: inkColor))
        .preferredColorScheme(.dark)
    }

    private func row(_ session: CodexSession) -> some View {
        let selected = session.id == selection.selected
        let working = session.running && session.approval == nil
        return Button {
            selection.open(session)
        } label: {
            SidebarThread(
                title: session.project, subtitle: session.subtitle, selected: selected, unread: session.unread,
                working: working, urgent: session.approval != nil,
                metadata: working ? nil : Text(verbatim: session.status))
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(session.project + " · " + session.subtitle)
    }
}

struct CodexTranscript: View {
    let selection: CodexSelection
    let id: String
    @ObservedObject var search = TranscriptFind()
    @ObservedObject private var monitor = CodexMonitor.shared
    @State private var history = CodexTimeline()
    @State private var latestReply: CodexReply?
    @State private var snapshot: CodexSnapshot?
    @State private var request = 0

    var body: some View {
        if let source = monitor.sidebar.first(where: { $0.id == id }) {
            let session = history.latest(source)
            pane(session)
                .task(id: request) {
                    guard !testing, source.threadURL != nil else { return }
                    history.loading = true
                    do {
                        let page = try await CodexServer.shared.turns(id, cursor: history.next)
                        let replies = await Task.detached(priority: .userInitiated) {
                            page.data.filter { $0.id != source.turn }.map { CodexReply(source.recorded($0)) }
                        }.value
                        guard !Task.isCancelled else { return }
                        history.prepend(replies, nextCursor: page.nextCursor)
                    } catch {
                        guard !Task.isCancelled else { return }
                        history.unavailable = true
                    }
                    history.loading = false
                }
                .task(id: source.turn + ":" + source.answer) {
                    guard !source.answer.isEmpty else { return }
                    let reply = await Task.detached(priority: .userInitiated) { CodexReply(source) }.value
                    guard !Task.isCancelled else { return }
                    latestReply = reply
                }
                .onChange(of: source.turn) { turn in
                    if let latestReply, latestReply.id != turn {
                        history.remember(latestReply)
                        self.latestReply = nil
                    }
                }
                .task(id: session.turn + session.running.description) {
                    snapshot = nil
                    guard !testing, session.threadURL != nil, !session.turn.isEmpty else { return }
                    var failures = 0
                    repeat {
                        do {
                            let result = try await CodexServer.shared.activity(id, turn: session.turn)
                            guard !Task.isCancelled else { return }
                            snapshot = result
                            failures = 0
                        } catch {
                            failures += 1
                            if failures >= 3 { return }
                        }
                        guard session.running else { return }
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                    } while !Task.isCancelled
                }
        } else {
            Text("Session ended")
        }
    }

    private func pane(_ current: CodexSession) -> some View {
        var session = current
        if let snapshot { session.enrich(snapshot) }
        let reply =
            latestReply?.id == session.turn ? latestReply : history.replies.last(where: { $0.id == session.turn })
        return VStack(alignment: .leading, spacing: PaneTypography.headerGap) {
            HStack(spacing: 10) {
                Text(verbatim: session.project).lineLimit(1)
                Text(verbatim: "/ " + (session.title.isEmpty ? "Codex" : session.title))
                    .lineLimit(1).opacity(0.65).help(session.title)
                Spacer(minLength: 0)
                if history.unavailable {
                    Button("Retry history") { request += 1 }.disabled(history.loading)
                }
                if let duration = session.duration { Text(duration).opacity(0.6) }
                if let url = session.threadURL {
                    Link("Open ↗", destination: url).opacity(0.78).help("Open this thread in Codex")
                }
            }
            .font(Font(PaneTypography.header))
            if session.turn.isEmpty {
                Text(
                    history.unavailable ? "History unavailable" : history.loaded ? "No saved turns" : "Loading history…"
                )
                .opacity(0.7)
            } else {
                if let approval = session.approval {
                    Text("Approval requested · Review in Codex").font(Font(displayFont(12, bold: true)))
                    CodexActivityText(event: approval, search: search, key: "approval")
                }
                CodexFeed(session: session, reply: reply, history: history, search: search, selection: selection) {
                    request += 1
                }
            }
        }
        .font(Font(PaneTypography.body)).foregroundColor(Color(nsColor: inkColor))
        .buttonStyle(.plain).preferredColorScheme(.dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct CodexSearchRows: PreferenceKey {
    static let defaultValue = [TranscriptFind.Row]()
    static func reduce(value: inout [TranscriptFind.Row], nextValue: () -> [TranscriptFind.Row]) {
        value += nextValue()
    }
}

private struct FeedFrame: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let rect = nextValue()
        if rect.height > 0 { value = rect }
    }
}

// Loading a reply while the reader is looking at older commands must not clear its dot.
private struct VisibleReply: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

struct CodexFeed: View {
    let session: CodexSession
    let reply: CodexReply?
    let history: CodexTimeline
    @ObservedObject var search: TranscriptFind
    let selection: CodexSelection
    let older: () -> Void
    // Offset changes should not rebuild the entire transcript on every scroll event.
    private final class Viewport {
        var frame = CGRect.zero
        var firstID: String?
        var following = true
    }
    @State private var viewport = Viewport()

    var body: some View {
        GeometryReader { bounds in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        ForEach(history.replies) { item in
                            if item.id != session.turn {
                                turn(item.session, reply: item, size: bounds.size, latest: false)
                            }
                        }
                        turn(session, reply: reply, size: bounds.size, latest: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
                    .background(
                        GeometryReader { content in
                            Color.clear.preference(key: FeedFrame.self, value: content.frame(in: .named("codexFeed")))
                        })
                }
                .coordinateSpace(name: "codexFeed")
                .onPreferenceChange(VisibleReply.self) { turn in
                    guard selection.selected == session.id else { return }
                    selection.visibleReply = turn.map { (session.id, $0) }
                }
                .scrollIndicators(.never)
                .onPreferenceChange(CodexSearchRows.self) { search.update($0) }
                .onPreferenceChange(FeedFrame.self) { value in
                    guard value.height > 0 else { return }
                    let moved = viewport.frame.height == value.height && viewport.frame.minY != value.minY
                    let nearTop = value.minY >= -80
                    let atBottom = value.maxY <= bounds.size.height + 4
                    let initial = viewport.frame == .zero
                    if moved { viewport.following = atBottom }
                    let first = history.replies.first?.id ?? session.turn
                    if let oldID = viewport.firstID, oldID != first && !viewport.following {
                        // Pin the previous first reply to its exact offset after a prepend.
                        reader.scrollTo(
                            "start:" + oldID,
                            anchor: UnitPoint(x: 0, y: viewport.frame.minY / max(1, bounds.size.height)))
                    } else if initial || (viewport.following && !moved && value.height != viewport.frame.height) {
                        revealLatest(reader)
                    }
                    viewport.firstID = first
                    viewport.frame = value
                    if nearTop && (moved || value.height <= bounds.size.height), history.next != nil,
                        !history.loading, !history.unavailable
                    {
                        older()
                    }
                }
                .onChange(of: reply?.id) { _ in
                    if viewport.following { revealLatest(reader) }
                }
                .onChange(of: search.target) { hit in
                    if let hit { viewport.following = false; reader.scrollTo(hit.id, anchor: .center) }
                }
            }
        }
    }

    private func revealLatest(_ reader: ScrollViewProxy) {
        if session.running || (reply == nil && !session.answer.isEmpty) {
            reader.scrollTo("end", anchor: .bottom)
        } else if let reply, !reply.blocks.isEmpty {
            reader.scrollTo("answer:" + reply.id, anchor: .top)
        } else {
            reader.scrollTo(session.turn, anchor: .top)
        }
    }

    private func turn(_ value: CodexSession, reply: CodexReply?, size: CGSize, latest: Bool) -> some View {
        CodexTurn(
            source: value, reply: reply, search: search, width: max(1, size.width - 8), viewportHeight: size.height,
            latest: latest
        ) { path, diff in
            selection.openFile(path, session: value, diff: diff)
        }
        .background(alignment: .top) { Color.clear.frame(height: 0).id("start:" + value.turn) }
        .id(value.turn)
    }
}

private struct CodexTurn: View {
    let source: CodexSession
    let reply: CodexReply?
    @ObservedObject var search: TranscriptFind
    let width: CGFloat
    let viewportHeight: CGFloat
    let latest: Bool
    let openFile: (String, Bool) -> Void
    @State private var expanded = false
    @State private var details: CodexSession?
    @State private var detailFailed = false

    private var session: CodexSession { details ?? source }
    private var prefix: String { source.turn + ":" }
    // History pages contain answers only. Fetch an older command log on demand.
    private var canLoadCommands: Bool { !latest && source.savedStatus != nil && source.calls.isEmpty }
    private var showCalls: Bool { !canLoadCommands || expanded }
    private var showProgress: Bool { session.answer.isEmpty && session.calls.isEmpty && !session.progress.isEmpty }

    private var rows: [TranscriptFind.Row] {
        var result = [TranscriptFind.Row]()
        if showProgress { result.append(.init(prefix + "progress", session.progress)) }
        if showCalls {
            for call in session.calls {
                if !call.event.edits.isEmpty && !call.event.failed && !call.pending {
                    for (index, edit) in call.event.edits.enumerated() {
                        result.append(.init(prefix + "edit:\(call.id):\(index)", edit.path))
                    }
                } else {
                    let visible = call.event.commandText?.layout?.visible ?? call.event.displayText
                    result.append(.init(prefix + "call:" + call.id, visible))
                }
                if !call.event.detail.isEmpty { result.append(.init(prefix + "detail:" + call.id, call.event.detail)) }
            }
        }
        result += reply?.rows ?? []
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let date = session.started ?? session.ended {
                let stamp = Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(Font(PaneTypography.caption)).opacity(0.62)
                if canLoadCommands {
                    Button {
                        expanded.toggle()
                    } label: {
                        stamp
                    }
                    .help(expanded ? "Hide commands" : "Show commands for this run")
                } else {
                    stamp
                }
            }
            if expanded && session.calls.isEmpty {
                Text(detailFailed ? "Unavailable" : details == nil ? "Loading…" : "No recorded commands")
                    .opacity(0.65)
            }
            if showProgress {
                search.text(AttributedString(session.progress), id: prefix + "progress")
                    .lineSpacing(PaneTypography.lineSpacing).textSelection(.enabled).id(prefix + "progress")
            } else if session.running && session.approval == nil && session.calls.isEmpty {
                Text(verbatim: session.subtitle).opacity(0.7)
            }
            if showCalls {
                ForEach(session.calls) { call in entry(call) }
            }
            if session.end == .interrupt || session.savedStatus == "interrupted" {
                Text("Interrupted").opacity(0.7)
            } else if session.end == .stop && session.answer.isEmpty && !showProgress {
                Text(session.savedStatus == "failed" ? "Turn failed" : "Finished · No final message received")
                    .opacity(0.7)
            }
            if !session.running, let reply, !reply.blocks.isEmpty {
                CodexAnswerView(blocks: reply.blocks, search: search, width: width)
                    .environment(\.openURL, answerLink)
                    .background {
                        if latest && source.unread {
                            GeometryReader { area in
                                let rect = area.frame(in: .named("codexFeed"))
                                Color.clear.preference(
                                    key: VisibleReply.self,
                                    value: rect.maxY >= 12 && rect.minY <= viewportHeight - 12 && rect.height > 0
                                        ? source.turn : nil)
                            }
                        }
                    }
                    .id("answer:" + reply.id)
            }
            if latest { Color.clear.frame(height: 1).id("end") }
        }
        .preference(key: CodexSearchRows.self, value: rows)
        .task(id: expanded) {
            guard expanded, !latest, details == nil, source.savedStatus != nil, !testing else { return }
            detailFailed = false
            do {
                let snapshot = try await CodexServer.shared.activity(source.id, turn: source.turn)
                guard !Task.isCancelled else { return }
                var recorded = source
                recorded.enrich(snapshot)
                details = recorded
            } catch {
                if !Task.isCancelled { detailFailed = true }
            }
        }
    }

    private var answerLink: OpenURLAction {
        OpenURLAction { url in
            if ["https", "http"].contains(url.scheme) { return .systemAction }
            guard (url.isFileURL || url.scheme == nil), url.host == nil else { return .discarded }
            openFile(url.path + (url.fragment.map { "#" + $0 } ?? ""), false)
            return .handled
        }
    }

    private func label(_ title: String) -> some View {
        Text(title).tracking(0.7).font(Font(PaneTypography.caption)).opacity(0.68)
    }

    private func entry(_ call: CodexSession.Call) -> some View {
        let event = call.event
        let outcome = event.exitCode.map { "Exit \($0)" } ?? (event.failed ? "Failed" : "")
        let result = [outcome, call.duration].filter { !$0.isEmpty }.joined(separator: " · ")
        let state = call.pending ? (session.running ? "Running" : "No result") : (result.isEmpty ? "Done" : result)
        let key = prefix + "call:" + call.id
        let detail = prefix + "detail:" + call.id
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                label(event.kind.uppercased())
                Spacer()
                label(state)
            }
            if !event.edits.isEmpty && !event.failed && !call.pending {
                ForEach(Array(event.edits.enumerated()), id: \.offset) { index, edit in
                    let fileID = prefix + "edit:\(call.id):\(index)"
                    Button {
                        openFile(edit.path, true)
                    } label: {
                        search.text(AttributedString(edit.path), id: fileID)
                    }.id(fileID)
                }
            } else {
                CodexActivityText(event: event, search: search, key: key)
            }
            if !event.detail.isEmpty && event.detail != outcome {
                search.text(AttributedString(event.detail), id: detail).font(Font(displayFont(12))).opacity(0.78).id(
                    detail)
            }
        }.id(key)
    }
}
