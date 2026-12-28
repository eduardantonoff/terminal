import SwiftUI

private func fixture(
    _ event: String, id: String = "command", turn: String = "turn", name: String = "Bash",
    command: String = "git diff --stat", session: String = "session",
    answer: String = "", response: Any = ["output": "private\n2 files changed, 8 insertions(+)"]
)
    -> Data
{
    try! JSONSerialization.data(withJSONObject: [
        "hook_event_name": event, "session_id": session, "turn_id": turn, "cwd": "/tmp/Workspace",
        "tool_name": name, "tool_use_id": id, "tool_input": ["command": command], "tool_response": response,
        "prompt": "private", "last_assistant_message": answer,
    ])
}

private func checkCodexHistory() throws {
    let json = JSONDecoder()
    let id = UUID().uuidString
    let thread = CodexThread(
        id: id, name: "One\n task", cwd: "/tmp/Workspace", updatedAt: 1, parentThreadId: nil, ephemeral: false)
    let child = CodexThread(
        id: UUID().uuidString, name: "Child", cwd: "/", updatedAt: 2, parentThreadId: id, ephemeral: false)
    precondition(CodexThread.recent([thread, child, thread]).map(\.id) == [id])
    let source = CodexSession(thread)
    precondition(source.subtitle == "One task" && !source.running)

    let page = try json.decode(
        CodexPage<CodexSavedTurn>.self,
        from: Data(
            """
            {"data":[
              {"id":"turn","status":"interrupted","items":[{"type":"userMessage","content":"private"}]},
              {"id":"old","status":"completed","startedAt":10,"completedAt":13,"durationMs":3000,
               "items":[{"type":"reasoning","text":"private"},{"type":"agentMessage","phase":"final_answer","text":"Done"}]}
            ],"nextCursor":"more"}
            """.utf8))
    var history = CodexTimeline()
    let pageReplies = page.data.map { CodexReply(source.recorded($0)) }
    history.prepend(pageReplies, nextCursor: page.nextCursor)
    precondition(
        history.replies.map(\.id) == ["old", "turn"] && history.latest(source).answer.isEmpty && history.next == "more")
    let old = history.replies[0].session
    precondition(old.answer == "Done" && old.duration == "3s")
    var live = CodexSession(CodexEvent(fixture("PreToolUse", command: "swift test", session: id))!)
    live.apply(CodexEvent(fixture("PreToolUse", command: "swift test", session: id))!)
    history.prepend(pageReplies, nextCursor: nil)
    precondition(history.replies.count == 2 && history.latest(live).running && history.next == nil)
    history.remember(pageReplies[1])
    precondition(history.replies.count == 2)
    let entries = try json.decode(
        [CodexItemEntry].self,
        from: Data(
            """
            [
              {"turnId":"old","item":{"type":"agentMessage","phase":"commentary","text":"Stale"}},
              {"turnId":"turn","item":{"type":"agentMessage","phase":"commentary","text":"Checking changes"}},
              {"turnId":"turn","item":{"type":"commandExecution","id":"command","command":"/bin/zsh -lc 'swift test'",
                "status":"failed","exitCode":2,"durationMs":1350,"aggregatedOutput":"private"}},
              {"turnId":"turn","item":{"type":"commandExecution","id":"other","command":"swift test",
                "status":"completed","exitCode":0,"durationMs":25}}
            ]
            """.utf8))
    let snapshot = CodexSnapshot(turn: "turn", entries: entries)
    live.enrich(snapshot)
    precondition(live.running && live.progress == "Checking changes" && live.calls.count == 1)
    precondition(live.calls[0].event.failed && live.calls[0].duration == "1.4s" && live.calls[0].event.exitCode == 2)
    var restored = source.recorded(page.data[0])
    restored.enrich(snapshot)
    precondition(restored.calls.count == 2 && restored.calls[0].duration == "25ms")
    precondition(restored.calls[1].event.displayText == "swift test")
    precondition(restored.calls[1].event.commandText?.styled == CodexSyntax.highlight("swift test", language: "sh"))
    precondition(restored.calls[1].event.check == "Tests" && restored.calls[1].event.result == "Failed · Exit 2")
    let publicData = try JSONEncoder().encode(restored.calls.map(\.event))
    precondition(!String(decoding: publicData, as: UTF8.self).contains("private"))
    var stale = old
    stale.enrich(snapshot)
    precondition(stale.calls.isEmpty && stale.progress.isEmpty)
    print("Codex title deduplication, turn history, commentary, command IDs and exit statuses verified")
}

func checkCodex() throws {
    try checkCodexHistory()
    MainActor.assumeIsolated { checkCodexEndings() }
    let blocks = CodexBlock.render(
        """
        ## Result
        - See [test](Sources/test.swift)
        - Touched `test.swift`

        ~~~swift
        let a = 1
        ~~~

        | A | B |
        |---|---|
        | 1 | 2 |
        """)
    precondition(blocks.dropLast().map(\.style) == [.heading, .paragraph, .paragraph, .code("swift")])
    precondition(blocks[1].marker == "•" && blocks[2].marker == "•")
    precondition(blocks[2].content.runs.contains { $0.link?.path == "test.swift" })
    guard case .table(let table) = blocks[4].style else { preconditionFailure() }
    precondition(table.rows[1].map { String($0.characters) } == ["1", "2"])
    let sample = CodexBlock.render(
        """
        | Feature | Usefulness | Priority |
        | --- | --- | ---: |
        | Conversation history | Review earlier tasks after restarting Lumen. | P0 |
        | | See [example](example.swift) | P1 |

        1. First
           - Nested
        """)
    guard case .table(let features) = sample[0].style else { preconditionFailure() }
    precondition(features.rows[2][0].characters.isEmpty && features.rows[2][1].runs.contains { $0.link != nil })
    precondition(features.widths(in: 320) == nil)
    let widths = features.widths(in: 650)!
    let spacing = CGFloat(widths.count - 1) * CodexTable.gap
    precondition(abs(widths.reduce(0, +) + spacing - 650) < 0.01 && widths[2] < widths[0])
    precondition(sample[1].marker == "1." && sample[2].marker == "•" && sample[2].depth == 2)
    precondition(sample[0].searchRows.last?.text == "P1")
    precondition(CodexReference("../escape", directory: "/tmp/Workspace") == nil)
    precondition(CodexReference("test.swift:42", directory: "/tmp/Workspace", parseLine: true)?.line == 42)
    let first = CodexEvent(fixture("PreToolUse"))!
    let done = CodexEvent(fixture("PostToolUse"))!
    let test = CodexEvent(fixture("PreToolUse", id: "test", command: "pytest -q tests/test_runner.py"))!
    precondition(first.title == "git diff --stat" && test.title == "pytest -q tests/test_runner.py")
    precondition(first.project == "Workspace" && done.detail == "2 files changed, 8 insertions(+)")
    var session = CodexSession(first)
    session.apply(first)
    session.apply(test)
    precondition(session.active == 2)
    session.apply(done)
    session.apply(first)
    precondition(session.active == 1 && session.calls.count == 2)
    let failed = CodexEvent(fixture("PostToolUse", id: "test", response: ["exit_code": 2]))!
    session.apply(failed)
    session.apply(CodexEvent(fixture("Stop"))!)
    precondition(!session.running && session.active == 0 && session.calls.last?.event.failed == true)
    session.apply(CodexEvent(fixture("PostToolUse", turn: "new"))!)
    session.apply(CodexEvent(fixture("PreToolUse", turn: "new"))!)
    session.apply(CodexEvent(fixture("Stop"))!)
    precondition(session.running && session.active == 0 && session.calls.count == 1)
    session.apply(CodexEvent(fixture("Interrupt", turn: "new"))!)
    precondition(session.status == "Interrupted")
    let edit = CodexEvent(
        fixture(
            "PreToolUse", name: "apply_patch",
            command: "*** Begin Patch\n*** Update File: agent/runner.py\n@@\n-old\n+private\n*** End Patch"))!
    precondition(edit.title == "agent/runner.py" && edit.detail == "+1  −1")
    let mcp = CodexEvent(fixture("PostToolUse", name: "mcp__fs__read", response: ["isError": true]))!
    precondition(mcp.title == "fs / read" && mcp.failed)
    let text = CodexEvent(fixture("PostToolUse", response: "Exit code: 1\nOutput:\n2 failed, 5 passed"))!
    precondition(text.failed && text.detail == "Exit 1 · 2 failed, 5 passed")
    let search = "rg -n 'session|monitor' Sources/Codex"
    let rg = CodexEvent(fixture("PreToolUse", command: search))!
    precondition(rg.title == search && rg.kind == "Search files")
    let py = CodexEvent(fixture("PreToolUse", command: "python3 scripts/report.py --dry-run"))!
    precondition(py.title == "python3 scripts/report.py --dry-run")
    let inline = CodexEvent(
        fixture(
            "PreToolUse",
            command: "python3 - <<'PY'\nfrom pathlib import Path\nPath('report.py').write_text('private')\nPY"))!
    precondition(inline.title == "python3 · inline script · import pathlib · report.py")
    let script = "python3 - <<'PY'\nprint('hello')\nPY\ncustom-tool  --config 'my file' | sort > out.txt"
    let input = "rg -n 'π 🚀' Sources | sort --ignore-case\n" + script
    let highlighted = CodexSyntax.highlight(input, language: "shell")
    precondition(String(highlighted.characters).utf8.elementsEqual(input.utf8))
    let tokens: [String: CodeSyntax.Tone] = [
        "rg": .function, "'π 🚀'": .string, "|": .op, "--ignore-case": .decorator,
        "print": .function, "'hello'": .string, "custom-tool": .function,
    ]
    for (word, tone) in tokens {
        precondition(
            highlighted.runs.contains {
                String(highlighted[$0.range].characters) == word && $0.foregroundColor == Color(nsColor: tone.color)
            }, "Unexpected highlighting for \(word)")
    }
    let body = "import json\nfor i in range(3):\n    print('π', i)"
    let python = CodexSyntax.highlight(body, language: "py")
    for (prefix, readsCode) in [
        ("ssh -o BatchMode=yes -o ConnectTimeout=10 user@host 'sudo python3 -B -u -'", true),
        ("ssh -i 'key file' host \"sudo -u user /usr/bin/python3.12 -u -\"", true),
        ("ssh host python3 -B -", true), ("cd project && sudo python3 -u", true),
        ("cat > .build/codex-layout/example.py", true), ("cat >> 'new file.py'", true),
        ("tee -a example.py", true), ("cat > data.txt", false),
        ("cat", false), ("ssh host 'cat'", false), ("python3 script.py", false),
        ("ssh host 'python3 -m json.tool'", false),
    ] {
        let command = prefix + " <<'PY'\n" + body + "\nPY\necho done"
        let rendered = CodexSyntax.highlight(command, language: "sh")
        precondition(String(rendered.characters).utf8.elementsEqual(command.utf8))
        let range = rendered.range(of: body)!
        let actual = AttributedString(rendered[range])
        if !readsCode {
            precondition(
                actual.runs.count == 1 && actual.foregroundColor == Color(nsColor: CodeSyntax.Tone.string.color))
        } else {
            precondition(actual == python, "Expected Python in \(prefix)")
        }
    }
    let swift = "let value = 42"
    let js = "const value = 42"
    let writes = "cat >> main.swift <<'SWIFT'\n\(swift)\nSWIFT\ncat <<EOF > index.js\n\(js)\nEOF"
    let mixed = CodexCommandLayout(writes)
    let embedded = mixed.parts.filter { $0.style == .code }
    precondition(
        embedded.map(\.value) == [
            CodexSyntax.highlight(swift, language: "swift"), CodexSyntax.highlight(js, language: "js"),
        ])
    precondition(mixed.visible == writes)
    let pipeline = "rg 'one | two' Sources | sort --ignore-case && echo 'a long enough command to wrap'"
    let wrapped = CodexCommandLayout(pipeline)
    precondition(wrapped.visible.hasPrefix("rg 'one | two' Sources |\n   sort --ignore-case &&\n   echo"))
    precondition(String(wrapped.original.characters) == pipeline)
    let long = script + "\n# " + String(repeating: "test ", count: 180) + "end"
    let before = CodexEvent(fixture("PreToolUse", name: "exec_command", command: long))!
    let packet = try JSONEncoder().encode(before)
    let fields = try JSONSerialization.jsonObject(with: packet) as! [String: Any]
    precondition(fields["commandText"] as? String == long && before.commandText?.styled == nil)
    let received = try JSONDecoder().decode(CodexEvent.self, from: packet)
    precondition(received.commandText?.styled == CodexSyntax.highlight(long, language: "sh"))
    let after = CodexEvent(fixture("PostToolUse", name: "exec_command", command: ""))!
    for pair in [[received, after], [after, received]] {
        var run = CodexSession(before)
        for event in pair { run.apply(event) }
        run.apply(CodexEvent(fixture("Stop", answer: "Complete"))!)
        precondition(run.calls.count == 1 && !run.calls[0].pending && run.answer == "Complete")
        precondition(run.calls[0].event.displayText == long)
        precondition(run.calls[0].event.commandText?.styled == received.commandText?.styled)
    }
    let saved = CodexCommand(
        id: "id", raw: "/bin/zsh -lc '" + script.replacingOccurrences(of: "'", with: #"'\''"#) + "'",
        status: "completed", exit: 0, milliseconds: 10)
    precondition(saved.commandText?.plain == script)
    let http = CodexEvent(
        fixture(
            "PreToolUse",
            command: "curl -fsSL -H 'Authorization: Bearer private' 'https://name:private@example.org/docs?q=private'"))!
    precondition(http.title == "curl -fsSL example.org/docs" && http.commandText == nil)
    let plainURL = "curl -fsSL https://example.org/docs | head -10"
    precondition(CodexActivity.transcript(plainURL) == plainURL)
    precondition(CodexActivity.transcript("curl -u user:private https://example.org") == nil)
    let web = CodexActivity.describe(
        "webrun",
        input: [
            "search_query": [["q": "Swift concurrency", "domains": ["swift.org"]]],
            "open": [["ref_id": "https://example.org/docs?key=private", "lineno": 17]],
        ])
    precondition(
        web.kind == "Web" && web.title == "Search “Swift concurrency” swift.org\nOpen example.org/docs line 17")
    let nested = CodexActivity.describe(
        "web__run", input: ["arguments": #"{"find":[{"ref_id":"turn1view0","pattern":"sidebar"}]}"#])
    precondition(nested.title == "Find “sidebar” turn1view0")
    let token = CodexEvent(fixture("PreToolUse", command: "python3 report.py --token private"))!
    precondition(token.title == "python3 report.py [hidden]")
    let curl = CodexEvent(fixture("PostToolUse", command: "curl -H 'Bearer private' https://private"))!
    let assignment = CodexEvent(fixture("PreToolUse", command: "API_KEY=private ./deploy"))!
    let data = try JSONEncoder().encode([
        edit, done, curl, http, token, assignment, mcp, CodexEvent(fixture("UserPromptSubmit"))!,
    ])
    precondition(!String(decoding: data, as: UTF8.self).contains("private"))
    precondition(CodexEvent(Data()) == nil && CodexEvent(fixture("Unknown")) == nil)
    print("Codex event privacy, tool matching, overlapping calls, turn changes and interruption passed")
}

@MainActor private func checkCodexEndings() {
    let monitor = CodexMonitor()
    func send(_ phase: String, _ session: String, turn: String = "task") {
        monitor.receive(CodexEvent(fixture(phase, turn: turn, session: session))!)
    }

    let turns = CodexMonitor()
    func event(_ phase: String, command: String = "swift test", answer: String = "", code: Int = 0) {
        turns.receive(CodexEvent(fixture(phase, command: command, answer: answer, response: ["exit_code": code]))!)
    }
    event("PermissionRequest")
    precondition(turns.sessions[0].approval != nil && turns.unreadCount == 0)
    event("PostToolUse", code: 1)
    precondition(turns.sessions[0].approval == nil && turns.sessions[0].calls[0].event.result == "Failed · Exit 1")
    precondition(turns.sessions[0].calls[0].event.check == "Tests")
    let patch = "*** Update File: one.py\n-old\n+new\n*** Add File: two.py\n+new"
    for (id, code) in [("a", 0), ("b", 0), ("failed", 1)] {
        turns.receive(
            CodexEvent(
                fixture("PostToolUse", id: id, name: "apply_patch", command: patch, response: ["exit_code": code]))!)
    }
    event("Stop", answer: "Review")
    precondition(turns.unreadCount == 1)
    precondition(
        turns.sessions[0].changes == [.init(path: "one.py", added: 2, removed: 2), .init(path: "two.py", added: 2)])
    turns.receive(CodexEvent(fixture("Stop", turn: "next", answer: "No tools needed"))!)
    turns.receive(CodexEvent(fixture("UserPromptSubmit", turn: "next"))!)
    precondition(
        turns.sessions.count == 1 && turns.sessions[0].answer == "No tools needed" && turns.sessions[0].changes.isEmpty)

    turns.markRead(session: "session", turn: "turn")
    precondition(turns.unreadCount == 1)
    turns.markRead(session: "session", turn: "next")
    precondition(turns.unreadCount == 0)
    turns.receive(CodexEvent(fixture("Stop", turn: "next", answer: "No tools needed"))!)
    precondition(turns.unreadCount == 0)

    send("PreToolUse", "main")
    send("PostToolUse", "main")
    send("Stop", "review")
    send("Stop", "main", turn: "unrelated")
    precondition(monitor.sessions.count == 1 && monitor.sessions[0].running)
    send("Stop", "main")
    send("Stop", "main")
    precondition(monitor.sessions.count == 1 && monitor.sessions[0].calls.count == 1)
    precondition(monitor.sessions[0].status == "Finished")

    // A start by itself must neither add a sidebar row nor replace a previous answer.
    send("UserPromptSubmit", "background")
    send("UserPromptSubmit", "background")
    send("UserPromptSubmit", "main", turn: "followup")
    precondition(monitor.sessions.map(\.id) == ["main"] && monitor.sessions[0].status == "Finished")
    send("Stop", "main", turn: "followup")
    precondition(monitor.sessions[0].turn == "task")

    let replies = CodexMonitor()
    replies.receive(CodexEvent(fixture("UserPromptSubmit", session: "chat"))!)
    precondition(replies.sessions.isEmpty)
    replies.receive(CodexEvent(fixture("Stop", session: "chat", answer: "Hello"))!)
    precondition(replies.sessions.count == 1 && replies.sessions[0].answer == "Hello")
    replies.receive(CodexEvent(fixture("UserPromptSubmit", session: "parallel"))!)
    replies.receive(CodexEvent(fixture("PreToolUse", session: "parallel"))!)
    precondition(replies.sessions.count == 2 && replies.sessions[0].started != nil && replies.sessions[0].active == 1)

    precondition(replies.unreadCount == 1 && replies.sessions[0].status == "Working")
    replies.receive(CodexEvent(fixture("Stop", session: "parallel", answer: "Done"))!)
    precondition(replies.unreadCount == 2)
    replies.markRead(session: "chat", turn: "turn")
    precondition(replies.unreadCount == 1)

    send("UserPromptSubmit", "empty")
    send("Stop", "empty")
    send("Interrupt", "late")
    send("PermissionRequest", "late")
    send("UserPromptSubmit", "late")
    precondition(monitor.sessions.map(\.id) == ["main"])
    send("PostToolUse", "late")
    precondition(monitor.sessions.first?.status == "Interrupted" && monitor.sessions.first?.calls.count == 1)
    send("PreToolUse", "concurrent")
    precondition(Set(monitor.sessions.map(\.id)) == ["main", "late", "concurrent"])
    print("Codex hides unpaired starts and endings, preserves answers and reconciles delayed tool calls")
}

@MainActor private func checkFeed(_ panel: ConnectionPanel, window: NSWindow) {
    func create(_ index: Int) -> CodexReply {
        let answer =
            "## Test reply \(index)\n\n" + String(repeating: "A line of words to test window wrapping. ", count: 10)
        let event = CodexEvent(fixture("Stop", turn: "T\(index)", answer: answer))!
        var s = CodexSession(event)
        s.apply(event)
        return CodexReply(s)
    }
    func scroll(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.compactMap(scroll).first
    }
    var latest = create(10)
    var history = CodexTimeline()
    history.prepend([create(9), create(8), create(7)], nextCursor: "previous")
    let search = TranscriptFind()
    var requests = 0
    func feed() -> CodexFeed {
        CodexFeed(session: latest.session, reply: latest, history: history, search: search, selection: panel.activity) {
            requests += 1
        }
    }
    let view = NSHostingView(rootView: feed())
    view.sizingOptions = []
    view.frame = NSRect(x: 0, y: 0, width: 500, height: 350)
    window.contentView!.addSubview(view)
    defer { view.removeFromSuperview() }
    func wait(_ ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !ready() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(ready())
    }
    wait { scroll(view)?.documentVisibleRect.minY ?? 0 > 100 }
    let list = scroll(view)!
    // Allow the initial programmatic scroll to finish before simulating user input.
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    precondition(requests == 0)
    list.contentView.scroll(to: NSPoint(x: 0, y: 48))
    wait { requests == 1 }
    precondition(abs(list.documentVisibleRect.minY - 48) < 1)
    let height = list.documentView!.bounds.height
    let before = height - list.documentVisibleRect.minY
    history.prepend([create(6), create(5)], nextCursor: nil)
    view.rootView = feed()
    wait {
        list.documentView!.bounds.height > height
            && abs(list.documentView!.bounds.height - list.documentVisibleRect.minY - before) < 1
    }
    let offset = list.documentVisibleRect.minY
    history.remember(latest)
    latest = create(11)
    view.rootView = feed()
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    precondition(abs(list.documentVisibleRect.minY - offset) < 1)
    print("Codex feed opens at latest and preserves the reading position across older and new replies")
}

@MainActor func checkCodexPane(_ panel: ConnectionPanel, window: NSWindow) {
    checkFeed(panel, window: window)
    let recents = CodexMonitor()
    var rows = RecentRows()
    for index in [2, 1, 3, 4] {
        let time = Date(timeIntervalSince1970: Double(index))
        recents.receive(CodexEvent(fixture("PreToolUse", session: String(index)), time: time)!)
    }
    recents.receive(CodexEvent(fixture("Stop", session: "1"), time: Date(timeIntervalSince1970: 1))!)
    precondition(rows.canExpand(recents.sessions.count) && !rows.canExpand(3))
    precondition(rows.visible(recents.sessions).map(\.id) == ["4", "3", "2"])
    let room = 4 * RecentRows.rowHeight + SidebarStyle.rowHeight + 10
    precondition(rows.viewportHeight(count: 12, maxHeight: room) == 3 * RecentRows.rowHeight)
    rows.expanded = true
    precondition(rows.viewportHeight(count: 12, maxHeight: room) == 4 * RecentRows.rowHeight)
    precondition(rows.viewportHeight(count: 3, maxHeight: 3 * RecentRows.rowHeight) == 3 * RecentRows.rowHeight)
    precondition(rows.visible(recents.sessions).map(\.id) == ["4", "3", "2", "1"])
    let folder = "/tmp/lumen-" + UUID().uuidString
    let monitor = CodexMonitor.shared
    let listener = CodexChannel.listen(in: folder) { monitor.receive($0) }!
    defer {
        listener.cancel()
        try? FileManager.default.removeItem(atPath: folder)
    }
    let console = panel.activity.console!
    let shell = console.shell
    let script =
        "ssh -o BatchMode=yes -o ConnectTimeout=10 user@host 'sudo python3 -B -u -' <<'PY'\n"
        + "a=1\nif a:print('transcript_marker')\nPY\necho done"
    CodexChannel.forward(fixture("PreToolUse", command: script), in: folder)
    let stop = Date().addingTimeInterval(3)
    while monitor.sessions.isEmpty, Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    precondition(monitor.sessions.first?.active == 1)
    let expected = CodexSyntax.highlight(script, language: "sh")
    let command = monitor.sessions[0].calls.first!.event.commandText!
    precondition(command.styled == expected)
    let layout = command.layout!
    precondition(layout.parts.map(\.style) == [.shell, .continuation, .code, .shell])
    precondition(layout.visible.contains("a = 1\nif a:\n    print(") && layout.visible.hasSuffix("PY\necho done"))
    command.copyOriginal()
    precondition(appClipboard.string(forType: .string) == script)
    panel.activity.open(monitor.sessions[0])
    CodexChannel.forward(fixture("PostToolUse", command: script), in: folder)
    let longAnswer =
        "| Feature | Priority |\n|---|---|\n| History | P0 |\n\n"
        + String(repeating: "Testing long messages · ", count: 500) + "end"
    CodexChannel.forward(fixture("Stop", answer: longAnswer), in: folder)
    while monitor.sessions[0].running, Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    precondition(monitor.sessions[0].answer == longAnswer)
    let pane = console.previewView as! CodexPane
    precondition(!window.makeFirstResponder(shell.terminal))
    console.find(NSMenuItem())
    let bar = pane.search.bar!
    bar.field.stringValue = "transcript_marker"
    pane.search.findBarSearchTextChanged(bar)
    while pane.search.target == nil, Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    precondition(pane.search.target?.id == "turn:call:command")
    precondition(pane.search.target?.range == (layout.visible as NSString).range(of: "transcript_marker"))
    bar.field.stringValue = "Priority"
    pane.search.findBarSearchTextChanged(bar)
    while pane.search.target == nil, Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    precondition(pane.search.target?.id.hasSuffix(":0:1") == true)
    bar.field.stringValue = "messages"
    pane.search.findBarSearchTextChanged(bar)
    while pane.search.target == nil, Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    precondition(pane.search.target != nil && bar.frame.width > 0)
    console.closeFind()
    precondition(window.firstResponder === pane)
    precondition(monitor.sessions[0].active == 0 && !monitor.sessions[0].running)
    precondition(monitor.unreadCount == 0)
    precondition(console.previewView?.frame == console.shellFrame && console.tab.root.alphaValue == 0)
    let escape = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false, keyCode: 53)!
    let file = URL(fileURLWithPath: folder + "/example.swift")
    let entry = BrowserEntry(url: file, folder: false, change: Change(status: "?"))
    console.showFile(entry, repository: file.deletingLastPathComponent(), forceDiff: true, fromTranscript: true)
    precondition(console.previewView is DiffViewer && pane.isHidden)
    window.sendEvent(escape)
    precondition(console.previewView === pane && !pane.isHidden && window.firstResponder === pane)
    window.sendEvent(escape)
    precondition(panel.activity.selected == nil && console.previewView == nil && console.tab.root.alphaValue == 1)
    precondition(console.shell === shell && window.firstResponder === shell.terminal)
    print("Local Codex socket, pane updates and Escape to the original shell verified")
}
