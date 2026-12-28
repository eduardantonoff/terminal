import Foundation

func checkCore() throws {
    precondition(CodeSyntax.Tone.allCases.allSatisfy { $0.color != inkColor }, "Incomplete Solar palette")
    var layout = Workspace(layouts: [.pair(true, 0.5, .leaf("/"), .leaf("/"))], focus: [1], selected: 0)
    precondition(layout.isRestorable)
    layout.focus = [2]
    precondition(!layout.isRestorable)
    try checkTools()
    try checkSearchFiles()
    try checkGitBrowser()
    checkConnectionData()
    try checkFeishu()
    try checkCodex()
}

private func checkGitBrowser() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let folder = root.appendingPathComponent("Sub folder", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    func git(_ args: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments =
            [
                "-C", root.path, "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
                "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
            ] + args
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
    }
    try git("init", "-q")
    let file = folder.appendingPathComponent("[draft].txt")
    try Data("old\nkeep\n".utf8).write(to: file)
    let python = root.appendingPathComponent("pricing.py")
    let prefix = "doc = '''\n1\n2\n3\n4\n5\n"
    try Data((prefix + "old\n'''\n").utf8).write(to: python)
    try git("add", ".")
    try git("commit", "-qm", "Initial")
    try Data("new\nextra\nkeep\n".utf8).write(to: file)
    try Data("staged\n".utf8).write(to: folder.appendingPathComponent("new.txt"))
    try git("add", "Sub folder/new.txt")
    let updated = prefix + "new\n'''\n@cache\ndef total(x: int):\n\treturn f'🛒 {round(x, 2)}'  # price\n"
    try Data(updated.utf8).write(to: python)
    let tree = BrowserTree(root: root, expanded: [folder], hidden: false)
    let first = BrowserTree(root: root, expanded: [], hidden: false, update: .listing)
    precondition(first.repository == nil && first.children[root]?.first?.change == Change())
    let base = BrowserTree(root: root, expanded: [], hidden: false)
    let expanded = BrowserTree(root: root, expanded: [folder], hidden: false, previous: base, update: .expand)
    precondition(expanded.children == tree.children)
    let totals = tree.children[root]?.first?.change
    precondition(totals?.added == 3 && totals?.removed == 1)
    let entry = tree.children[folder]!.first { $0.url.lastPathComponent == "[draft].txt" }!
    let source = tree.children[root]!.first { $0.url.lastPathComponent == "pricing.py" }!
    let content = SourceContent(entry: source, repository: nil)
    precondition(content.string == updated)
    precondition(
        content.spans.contains {
            $0.tone == .function && (updated as NSString).substring(with: $0.range) == "round"
        })
    let diff = GitChanges.diffRows(root, file: source)
    let old = diff.compactMap(\.left).first { $0.text == "old" }!
    precondition(old.spans.first?.tone == .string)
    let right = diff.compactMap(\.right)
    precondition(right.first { $0.text == "new" }?.spans.first?.tone == .string)
    precondition(right.flatMap(\.spans).contains { $0.tone == .decorator })
    let last = right.last!
    let function = last.spans.first { $0.tone == .function }!
    precondition((last.text as NSString).substring(with: function.range) == "round")
    precondition(last.spans.last?.tone == .comment)
    let rows = GitChanges.diffRows(root, file: entry)
    precondition(rows[1].left?.spans.isEmpty == true)
    precondition(rows.count == 4 && rows[1].left?.text == "old" && rows[1].right?.text == "new")
    precondition(rows[2].left == nil && rows[3].right?.number == 3 && rows[3].left?.number == 2)
    // Incremental status must clear reverted files without losing unrelated changes.
    let changedPath = BrowserTree.physicalPath(file)
    try Data("old\nkeep\n".utf8).write(to: file)
    let partial = BrowserTree(
        root: root, expanded: [folder], hidden: false, previous: tree,
        update: .events([changedPath]))
    precondition(partial == BrowserTree(root: root, expanded: [folder], hidden: false))
    try Data("new\nextra\nkeep\n".utf8).write(to: file)
    let again = BrowserTree(
        root: root, expanded: [folder], hidden: false, previous: partial,
        update: .events([changedPath]))
    precondition(again == tree)
    let cancelled = BlockOperation()
    cancelled.cancel()
    precondition(GitChanges.read(root, paths: [root.path], task: cancelled) == nil)
    print("Incremental Git status, reverts and cancelled scans verified")
    let ignored = root.appendingPathComponent("cache.tmp")
    try Data("*.tmp\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
    try Data("total\n".utf8).write(to: ignored)
    let unusual = [":cache.tmp", "sub/file\tname.tmp", "line\nbreak.tmp"]
    precondition(GitChanges.ignored(root, paths: unusual + ["visible.swift"]) == Set(unusual))
    let chain = root.appendingPathComponent("src/features/auth", isDirectory: true)
    try FileManager.default.createDirectory(at: chain, withIntermediateDirectories: true)
    let browser = BrowserTree(root: root, expanded: [], hidden: false)
    precondition(browser.children[root]?.first { $0.url.lastPathComponent == "cache.tmp" }?.ignored == true)
    let sourceFolder = browser.children[root]!.first { $0.url.lastPathComponent == "src" && $0.folder }!.url
    precondition(browser.children[sourceFolder] == nil)
    let firstLevel = BrowserTree(
        root: root, expanded: [sourceFolder], hidden: false, previous: browser, update: .expand)
    precondition(firstLevel.children[sourceFolder]?.map(\.url.lastPathComponent) == ["features"])
    let features = firstLevel.children[sourceFolder]![0].url
    precondition(firstLevel.children[features] == nil)
    let secondLevel = BrowserTree(
        root: root, expanded: [sourceFolder, features], hidden: false, previous: firstLevel, update: .expand)
    precondition(secondLevel.children[features]?.map(\.url.lastPathComponent) == ["auth"])
    let hits = try ProjectMatch.search("TOTAL", root: root, includeHidden: false, task: BlockOperation())
    precondition(hits.count == 1 && hits.first?.file == python && hits.first?.line == 10)
    let edits = DiffRow.changes("old(a, keep, 1)", "new(a, keep, 2)")
    precondition(edits.new.map { ("new(a, keep, 2)" as NSString).substring(with: $0) } == ["new", "2"])
    for (file, sample) in [
        ("View.swift", "let price = 42"), ("ui.tsx", "const App = () => <p/>"),
        ("data.json", "{\"value\": 5}"), ("build.yml", "name: Test"),
        ("query.sql", "SELECT * FROM users"), ("Dockerfile", "FROM scratch"),
    ] {
        let syntax = CodeSyntax.spans(sample, file: root.appendingPathComponent(file))
        precondition(!syntax.isEmpty && syntax.allSatisfy { NSMaxRange($0.range) <= sample.utf16.count }, file)
    }
    let src = "func total() {\n    print(\"}\")\n}\n"
    let swift = root.appendingPathComponent("test.swift")
    let index = SourceIndex(src, spans: CodeSyntax.spans(src, file: swift))
    precondition(index.pairs[13] == src.utf16.count - 2 && index.indents[15] == 4)
    print("Grammars, indentation, bracket pairs, word diffs, Git exclusions and nested folders verified")
    try FileManager.default.removeItem(at: folder)
    let deleted = BrowserTree(root: root, expanded: [folder], hidden: false)
    precondition(deleted.children[root]?.first { $0.url.lastPathComponent == "Sub folder" }?.change.removed == 2)
    let refreshed = BrowserTree(
        root: root, expanded: [folder], hidden: false, previous: tree,
        update: .events([BrowserTree.physicalPath(folder)]))
    precondition(refreshed.children == deleted.children)
    let removed = deleted.children[folder]!.first { $0.deleted && $0.url == file }!
    precondition(SourceContent(entry: removed, repository: root).string == "old\nkeep\n")
    print("Git folder counts, staged and working changes, deleted paths and diff alignment verified")
}

private func checkConnectionData() {
    let hosts = ConnectionDirectory(config: "Host work-alias\n HostName 192.0.2.1\nHost * !ignored -oBad\nHost dev\n")
        .hosts
    precondition(hosts.count == 2 && hosts.contains { $0.name == "work-alias" && $0.address == "192.0.2.1" })
    precondition(!ConnectionDirectory.valid("example;id") && !ConnectionDirectory.valid("-V"))
    let directory = ConnectionDirectory(config: "Host dev1 dev2 dev3 dev4 dev5 dev6")
    let page = directory.available(excluding: ["dev1"], showAll: false)
    precondition(page.total == 5 && page.visible.map(\.name) == ["dev2", "dev3", "dev4"])
    let all = directory.available(excluding: ["dev1"], showAll: true)
    precondition(all.visible.count == 5 && all.visible.allSatisfy { $0.name != "dev1" })
    precondition(directory.available(excluding: ["dev1", "dev2", "dev3"], showAll: false).total == 3)
    let csv = ",bytes_in,bytes_out,rtt_avg,\nssh.123,16,8,,\ntcp4 127.0.0.1:48<->127.0.0.1:22,16,8,1.00 ms,"
    let reading = NetworkReading.parse(csv, allowed: [123])[123]!
    precondition(reading.address == "127.0.0.1" && reading.rtt == 1)
    precondition(NetworkReading.parse(csv, allowed: [900]).isEmpty)
    let gpu = RemoteMeters("welcome\nPH_METERS 42 68 94 12\n")
    precondition(gpu?.cpu == 42 && gpu?.ram == 68 && gpu?.gpu == 94)
    let server = RemoteMeters("PH_METERS 8 34 - 38")
    precondition(server?.gpu == nil && server?.disk == 38)
    precondition(RemoteMeters("PH_METERS 101 - - -") == nil)
}

private func checkSearchFiles() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let file = root.appendingPathComponent("text.txt")
    try Data("\u{feff}🛒\r\ntotal\r".utf8).write(to: file)
    try files.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: file)
    try Data("total\0".utf8).write(to: root.appendingPathComponent("binary"))
    try Data(repeating: 65, count: SourceFile.limit + 1).write(to: root.appendingPathComponent("large"))
    let text = try SourceFile.read(file)
    let hits = try ProjectMatch.search("total", root: root, includeHidden: false, task: BlockOperation())
    precondition(hits.count == 1 && hits[0].line == 2 && text == "🛒\ntotal\n")
    precondition((text as NSString).substring(with: hits[0].range) == "total")
    // A broken worktree must not cause a recursive scan of ignored files.
    try Data("gitdir: missing-metadata\n".utf8).write(to: root.appendingPathComponent(".git"))
    do {
        _ = try ProjectMatch.search("total", root: root, includeHidden: true, task: BlockOperation())
        preconditionFailure("Expected a Git listing failure")
    } catch CocoaError.fileReadUnknown {}
    print("Normalized search offsets, binary and symlink exclusion, failed Git enumeration verified")
}

private func checkTools() throws {
    do {
        _ = try ToolRunner.run("/usr/bin/printf", ["abcdef"], timeout: 2, limit: 5)
        preconditionFailure("Expected an output limit")
    } catch ToolRunner.Failure.outputLimit {}
    do {
        _ = try ToolRunner.run("/bin/sleep", ["2"], timeout: 0.1, limit: 1)
        preconditionFailure("Expected a timeout")
    } catch ToolRunner.Failure.timedOut {}
    print("Tool output limits and timeouts verified")
}
