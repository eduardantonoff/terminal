import AppKit
import SwiftTerm

#if SHELL_CHECK
    private func checkSaturnKeychain() throws {
        let store = SaturnKeychain(service: "local.lumen.console.saturn.test." + UUID().uuidString)
        defer { try? store.remove() }
        for _ in 0..<2 {
            let sample = Data(UUID().uuidString.utf8)
            try store.save(sample)
            let saved = try store.exists()
            let read = try store.read()
            precondition(saved && read == sample)
        }
        try store.remove()
        let session = SaturnSession(store: store)
        let first = Data(UUID().uuidString.utf8)
        try store.save(first)
        let initial = try session.key()
        try store.remove() // Simulate a second helper with no Keychain access.
        let reused = try session.key()
        precondition(initial == first && reused == first)
        let next = Data(UUID().uuidString.utf8)
        try session.replace(with: next)
        let updated = try session.key()
        precondition(updated == next)
        try session.replace(with: nil)
        let removed = try session.key()
        precondition(removed == nil)
        session.stop()
        let exists = try store.exists()
        precondition(!exists)
        print("Saturn Keychain save, read, replace and remove passed")
    }

    private func checkGitBrowser() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Sub folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ args: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root.path, "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
                                 "-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + args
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
        precondition(content.spans.contains {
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
        let ignored = root.appendingPathComponent("cache.tmp")
        try Data("*.tmp\n".utf8).write(to: root.appendingPathComponent(".gitignore"))
        try Data("total\n".utf8).write(to: ignored)
        let unusual = [":cache.tmp", "sub/file\tname.tmp", "line\nbreak.tmp"]
        precondition(GitChanges.ignored(root, paths: unusual + ["visible.swift"]) == Set(unusual))
        let chain = root.appendingPathComponent("src/features/auth", isDirectory: true)
        try FileManager.default.createDirectory(at: chain, withIntermediateDirectories: true)
        let browser = BrowserTree(root: root, expanded: [], hidden: false)
        precondition(browser.children[root]?.first { $0.url.lastPathComponent == "cache.tmp" }?.ignored == true)
        precondition(browser.children[root]?.contains { $0.compactName == "src/features/auth" } == true, String(describing: browser.children[root]))
        let hits = ProjectMatch.search("TOTAL", root: root, includeHidden: false, task: BlockOperation())
        precondition(hits.count == 1 && hits.first?.file == python && hits.first?.line == 10)
        let edits = DiffRow.changes("old(a, keep, 1)", "new(a, keep, 2)")
        precondition(edits.new.map { ("new(a, keep, 2)" as NSString).substring(with: $0) } == ["new", "2"])
        for (file, sample) in [("View.swift", "let price = 42"), ("ui.tsx", "const App = () => <p/>"),
                               ("data.json", "{\"value\": 5}"), ("build.yml", "name: Test"),
                               ("query.sql", "SELECT * FROM users"), ("Dockerfile", "FROM scratch")] {
            let syntax = CodeSyntax.spans(sample, file: root.appendingPathComponent(file))
            precondition(!syntax.isEmpty && syntax.allSatisfy { NSMaxRange($0.range) <= sample.utf16.count }, file)
        }
        let src = "func total() {\n    print(\"}\")\n}\n"
        let swift = root.appendingPathComponent("test.swift")
        let index = SourceIndex(src, spans: CodeSyntax.spans(src, file: swift), language: "swift")
        precondition(index.pairs[13] == src.utf16.count - 2 && index.headings[15] == "func total")
        print("Grammars, scope, bracket pairs, word diffs, Git exclusions and compact paths verified")
        try FileManager.default.removeItem(at: folder)
        let deleted = BrowserTree(root: root, expanded: [folder], hidden: false)
        precondition(deleted.children[root]?.first { $0.url.lastPathComponent == "Sub folder" }?.change.removed == 2)
        let refreshed = BrowserTree(root: root, expanded: [folder], hidden: false, previous: tree,
                                    update: .events([BrowserTree.physicalPath(folder)]))
        precondition(refreshed.children == deleted.children)
        let removed = deleted.children[folder]!.first { $0.deleted && $0.url == file }!
        precondition(SourceContent(entry: removed, repository: root).string == "old\nkeep\n")
        print("Git folder counts, staged and working changes, deleted paths and diff alignment verified")
    }

    private func checkConnections(_ view: Console) {
        let hosts = ConnectionDirectory(config: "Host work-alias\n HostName 192.0.2.1\nHost * !ignored -oBad\nHost dev\n").hosts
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
        let width = view.shellFrame.width
        view.toggleConnections()
        view.layoutSubtreeIfNeeded()
        precondition(view.shellFrame.width < width && view.snapshot().connections == true)
        view.toggleBrowser()
        view.layoutSubtreeIfNeeded()
        precondition(view.browser!.frame.maxX < view.shellFrame.minX && view.shellFrame.maxX < view.connections!.frame.minX)
        view.toggleBrowser()
        view.toggleConnections()
        view.layoutSubtreeIfNeeded()
        precondition(view.shellFrame.width == width && view.snapshot().connections == nil)
        print("Connections layout, SSH aliases, remote GPU and disk readings verified")
    }

    func checkShell(_ view: Console) {
        if ProcessInfo.processInfo.environment["PHOSHOR_TEST_KEYCHAIN"] == "1" {
            try! checkSaturnKeychain()
        }
        try! checkGitBrowser()
        checkConnections(view)
        var meter = MeterLevel()
        meter.sample(0.8, at: 0, motion: true)
        meter.sample(0.3, at: 1, motion: true)
        precondition(abs(meter.level(at: 1.18) - 0.55) < 0.001)
        precondition(meter.peakLevel(at: 1.4) == 0.8)
        precondition(!meter.animating(at: 3) && meter.peakLevel(at: 3) == 0.3)
        meter.sample(0.9, at: 4, motion: false)
        precondition(meter.level(at: 4) == 0.9 && !meter.animating(at: 4))
        let status = GitStatus("feature/search:origin:ahead 2, behind 1")
        precondition(status?.sync == "origin  ↑2  ↓1" && status?.branch == "feature/search")
        precondition(GitStatus("main:team:")?.sync == "team  synced")
        precondition(GitStatus("main::")?.sync == "local only")
        precondition(GitStatus("main:origin:gone")?.sync == "upstream missing")
        precondition(GitStatus("@abc1234::detached")?.sync == "detached HEAD")
        precondition(GitStatus("") == nil)
        let term = view.shell.terminal
        precondition(view.window?.firstResponder === term)
        precondition(term.font.familyName == "JetBrains Mono")
        func waitFor(_ marker: String) {
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                let data: Data = term.getBufferAsData(encoding: .utf8)
                if String(decoding: data, as: UTF8.self).contains(marker) { return }
            }
            fatalError("Shell did not return expected marker")
        }
        term.send(
            txt:
                " test -t 0 && test -n \"$PROMPT\" && test -z \"$RPROMPT$ZDOTDIR\" && cd /private/tmp && echo LUMEN-$((6*7))\r"
        )
        waitFor("LUMEN-42")
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        for reading in [view.stats.cpu, view.stats.ram, view.stats.diskFree] {
            precondition(reading.map { (0...1).contains($0) } == true)
        }
        print("Live CPU, RAM and disk readings verified")
        precondition(view.window?.firstResponder === term)
        // Exercise the real ZLE command and waiting overlay without an API request.
        term.send(txt: " _saturn_request() { sleep 8; }\r")
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        term.send(txt: "saturn How do I check staged changes?\r")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        MainActor.assumeIsolated { precondition(term.waitingCommand("saturn") != nil) }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(!view.shell.livePrompt.isHidden)
        }
        term.send(txt: "\u{3}")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        precondition(view.shell.livePrompt.isHidden)
        print("Saturn prompt placement and cancellation verified")
        if MainActor.assumeIsolated({ term.glyphDecay != nil }) {
            let old = CGRect(x: 10, y: 10, width: 10, height: 22)
            term.cursorMoved(from: old, to: old.offsetBy(dx: 10, dy: 0))
            let trace = term.layer?.sublayers?.last { $0.name == "phoshor.cursorTrace" }
            precondition(trace?.animation(forKey: "decay") != nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            precondition(trace?.superlayer == nil)
            print("Cursor persistence and cleanup verified")
        }
        let shellPID = term.process.shellPid
        // SwiftTerm round-trips colors through 16-bit components.
        func matches(_ color: NSColor, _ expected: NSColor) -> Bool {
            guard let rgb = color.usingColorSpace(.sRGB) else { return false }
            return abs(rgb.redComponent - expected.redComponent) <= 1.0 / 65535
                && abs(rgb.greenComponent - expected.greenComponent) <= 1.0 / 65535
                && abs(rgb.blueComponent - expected.blueComponent) <= 1.0 / 65535
        }
        precondition(matches(term.nativeBackgroundColor, screenColor))
        precondition(matches(term.nativeForegroundColor, NSColor(srgbRed: 0.86, green: 0.87, blue: 0.88, alpha: 1)))
        precondition(view.window?.appearance?.name == .darkAqua)
        for opacity in BackgroundOpacity.allCases {
            let item = opacityMenu.item(withTag: opacity.rawValue)!
            view.chooseOpacity(item)
            precondition(item.state == .on && window.isOpaque == (opacity == .solid))
            precondition(view.backdrop.isHidden == (opacity == .solid))
            precondition(view.backdrop.blendingMode == .behindWindow)
            precondition(view.backdrop.material == .hudWindow && view.backdrop.alphaValue == 0.5)
            precondition(view.tint.isHidden == (opacity == .solid))
            precondition(abs(view.tint.layer!.backgroundColor!.alpha - opacity.alpha) < 0.001)
            precondition(window.backgroundColor.alphaComponent == (opacity == .solid ? 1 : 0))
            precondition(term.backgroundOpacity == (opacity == .solid ? 1 : 0))
            precondition(term.nativeForegroundColor.alphaComponent == 1 && window.alphaValue == 1)
            precondition(term.process.shellPid == shellPID && window.firstResponder === term)
        }
        view.chooseOpacity(opacityMenu.item(withTag: 70)!)
        print("Three background opacities preserve text, focus and the running shell")
        view.chooseProfile(profileMenu.item(withTitle: "Balanced")!)
        precondition(view.fontSize == 17 && glowLevel == 0.65 && scanlineOpacity == 0.12)
        view.chooseProfile(profileMenu.item(withTitle: "Comfort")!)
        precondition(view.fontSize == 17 && glowLevel == 0.35 && scanlineOpacity == 0.07)
        view.chooseProfile(profileMenu.item(withTitle: "Classic")!)
        precondition(view.fontSize == 16 && glowLevel == 1 && scanlineOpacity == 0.18)
        precondition(term.process.shellPid == shellPID && view.window?.firstResponder === term)
        term.send(txt: " echo SESSION-$PWD\r")
        waitFor("SESSION-/private/tmp")
        term.send(txt: "git ch\t")
        waitFor("cherry-pick")
        term.send(txt: "\u{1b}")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        term.send(txt: "\u{15}")
        func settle(_ delay: Double = 0.35) {
            RunLoop.current.run(until: Date().addingTimeInterval(delay))
        }
        settle()
        precondition(view.shell.atPrompt)
        precondition(term.selectSemanticCommandOutput(), "command output markers")
        precondition(term.getSelection()?.contains("SESSION-/private/tmp") == true)
        term.send(txt: "echo should-disappear")
        settle()
        let key = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false, keyCode: 51)!
        window.sendEvent(key)
        term.send(txt: "echo EDIT-$((19+4))\r")
        waitFor("EDIT-23")
        settle()
        precondition(
            term.selectSemanticCommandOutput() && term.getSelection()?.contains("should-disappear") == false)
        print("Command selection and Command-Delete verified")
        let menu = view.shell.assist
        func press(_ code: UInt16, _ chars: String) {
            window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: code)!)
        }
        term.send(txt: "git di")
        settle(0.65)
        precondition(!menu.isHidden && menu.choices.first?.word == "diff")
        press(125, "\u{f701}")
        precondition(menu.selected == 1)
        press(126, "\u{f700}")
        press(48, "\t")
        settle(0.55)
        precondition(menu.choices.contains { $0.word == "--staged" })
        press(53, "\u{1b}")
        precondition(menu.isHidden)
        term.send(txt: "\u{15}git diff --st")
        settle(0.55)
        precondition(menu.choices.map(\.word) == ["--staged", "--stat"])
        term.send(txt: "\u{15}sleep 1\r")
        settle()
        precondition(!view.shell.atPrompt && menu.isHidden)
        settle(1.0)
        print("Command Assist, arrow navigation, Tab, Escape and foreground isolation verified")
        view.newTab()
        settle()
        precondition(view.tabs.count == 2 && view.shell.directory == "/private/tmp")
        let second = view.shell
        term.send(txt: " echo BACKGROUND\r")
        settle()
        precondition(term.owner?.unread == true)
        func sessionIndicators() -> [CALayer] {
            view.needsDisplay = true
            view.displayIfNeeded()
            return view.layer?.sublayers?.filter { $0.name == "Session indicator" } ?? []
        }
        let dots = sessionIndicators()
        precondition(dots.count == 2 && dots[1].bounds.width == 19)
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        precondition((dots[0].animation(forKey: "pulse") != nil) == motion)
        view.select(0)
        precondition(term.owner?.unread == false)
        precondition(sessionIndicators()[0].bounds.width == 19 && dots[0].animation(forKey: "pulse") == nil)
        view.select(1)
        print("Background activity and read state verified")
        let item = NSMenuItem()
        view.split(item)
        settle()
        precondition(view.sessions.count == 3 && view.shell !== second)
        let side = view.shell
        item.tag = 1
        view.split(item)
        settle()
        precondition(view.sessions.count == 4 && view.shell !== side)
        let layout = try! JSONEncoder().encode(view.tab.root.paneLayout)
        let restored = try! JSONDecoder().decode(PaneLayout.self, from: layout).build(in: view)
        precondition(restored.panes.count == 3)
        precondition(view.sessions.allSatisfy { $0.running && !$0.busy })
        print("Nested split and layout test passed")
        view.shell.terminal.send(txt: " sleep 5\r")
        settle()
        precondition(view.shell.busy)
        view.shell.terminal.send(txt: "\u{3}")
        settle(0.7)
        precondition(!view.shell.busy)
        view.closePane()
        precondition(view.shell === side && view.sessions.count == 3)
        view.closePane()
        precondition(view.shell === second && view.sessions.count == 2)
        view.closeTab()
        precondition(view.shell.terminal === term && view.sessions.count == 1)
        precondition(sessionIndicators().isEmpty)
        print("Foreground job, collapse, tab close and focus verified")
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = fixture.appendingPathComponent("Pilot's notes", isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! Data().write(to: fixture.appendingPathComponent(".hidden"))
        term.send(txt: "cd -- " + Shell.quote(fixture.path) + "\r")
        settle()
        view.shell.updateDirectory()
        view.toggleBrowser()
        settle()
        let list =
            view.browser!.subviews.compactMap { $0 as? NSScrollView }.first!.documentView as! NSOutlineView
        precondition(view.browser!.subviews.compactMap { $0 as? NSButton }.count == 1)
        func expectRows(_ count: Int) {
            let deadline = Date().addingTimeInterval(3)
            while list.numberOfRows != count && Date() < deadline { settle(0.05) }
            precondition(list.numberOfRows == count)
        }
        expectRows(1)
        let child = folder.appendingPathComponent("nested.txt")
        try! Data().write(to: child)
        let node = list.item(atRow: 0)!
        list.expandItem(node)
        expectRows(2)
        settle(0.5)
        list.collapseItem(node)
        expectRows(1)
        list.expandItem(node)
        precondition(list.numberOfRows == 2)
        try! FileManager.default.removeItem(at: child)
        expectRows(1)
        list.collapseItem(node)
        let external = fixture.appendingPathComponent("snippet.py")
        try! Data("# %%\nx = 1\n".utf8).write(to: external)
        expectRows(2)
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let returnKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        list.keyDown(with: returnKey)
        settle()
        let viewer = view.previewView as! SourceViewer
        precondition(view.tab.root.alphaValue == 0 && !viewer.drawsBackground)
        precondition(viewer.loaded && !viewer.text.isEditable && viewer.text.isSelectable)
        precondition(viewer.text.string == "# %%\nx = 1\n")
        list.deselectAll(nil)
        view.toggleHidden()
        expectRows(3)
        precondition(view.previewView === viewer)
        view.toggleHidden()
        expectRows(2)
        view.closePreview()
        precondition(view.previewView == nil && window.firstResponder === term)
        precondition(view.tab.root.alphaValue == 1)
        view.searchProject()
        let panel = view.browser!.search!
        let input = panel.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
        input.stringValue = "x = 1"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        settle(0.6)
        window.sendEvent(returnKey)
        settle()
        let match = view.previewView as! SourceViewer
        precondition(match.text.selectedRange() == NSRange(location: 5, length: 5))
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        window.sendEvent(escape)
        settle()
        precondition(view.browser?.search == nil && list.selectedRow == 1 && view.previewView === match)
        window.sendEvent(escape)
        precondition(view.previewView == nil && window.firstResponder === term)
        print("Project search, Return, selected match, Escape and file reveal verified")
        print("Read-only Python preview, terminal focus and browser refresh verified")
        let longText = String(repeating: "x = 2\n", count: 5000) + "end"
        try! Data(longText.utf8).write(to: external, options: .atomic)
        view.showFile(BrowserEntry(url: external, folder: false, change: Change()), repository: nil)
        settle(0.7)
        let large = view.previewView as! SourceViewer
        precondition(large.text.string == longText)
        precondition(large.text.frame.height > 75000)
        large.text.scrollRangeToVisible(NSRange(location: longText.utf16.count - 3, length: 3))
        settle(0.2)
        precondition(large.contentView.bounds.minY > 70000, "\(large.contentView.bounds) \(large.text.frame)")
        view.closePreview()
        print("Cached expansion, nested deletion, changed preview and large-file scrolling verified")
        try! FileManager.default.removeItem(at: external)
        expectRows(1)
        list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        term.send(txt: "echo pending")
        settle()
        let enter = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        list.keyDown(with: enter)
        settle()
        view.shell.updateDirectory()
        // The kernel may report /private/var for a fixture created under /var.
        func sameDirectory(_ expected: URL) -> Bool {
            let actual = URL(fileURLWithPath: view.shell.directory)
            let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
            let id = try! actual.resourceValues(forKeys: keys).fileResourceIdentifier
            return id?.isEqual(try! expected.resourceValues(forKeys: keys).fileResourceIdentifier) == true
        }
        precondition(sameDirectory(fixture))
        term.send(txt: "\u{15}")
        view.toggleHidden()
        settle()
        precondition(list.numberOfRows == 2)
        list.keyDown(with: enter)
        settle()
        view.shell.updateDirectory()
        precondition(sameDirectory(folder))
        view.toggleBrowser()
        term.send(txt: "cd /private/tmp\r")
        settle()
        try! FileManager.default.removeItem(at: fixture)
        print("Browser visibility, pending command protection and folder navigation verified")
        precondition(PromptTerminal.needsConfirmation("command\n"))
        precondition(PromptTerminal.needsConfirmation("\u{1b}[201~"))
        precondition(!PromptTerminal.needsConfirmation("echo hello"))
        view.newTab()
        settle(0.6)
        view.tab.title = "Build"
        view.split(NSMenuItem())
        settle(0.7)
        view.closeTab()
        settle()
        precondition(view.tabs.count == 1)
        view.reopenTab()
        settle(0.7)
        precondition(view.tab.title == "Build" && view.tab.root.panes.count == 2)
        view.browserWidth = 275
        view.toggleBrowser()
        let data = try! JSONEncoder().encode(view.snapshot())
        let saved = try! JSONDecoder().decode(Workspace.self, from: data)
        let other = delegate.create(state: saved)
        let copy = other.terminalConsole
        settle(0.9)
        precondition(delegate.windows.count == 2 && copy.sessions.count == 3)
        precondition(!other.isOpaque && copy.sessions.allSatisfy { $0.terminal.backgroundOpacity == 0 })
        let solid = opacityMenu.item(withTag: 100)!
        precondition(solid.target === copy)
        copy.chooseOpacity(solid)
        precondition(window.isOpaque && other.isOpaque)
        precondition((view.sessions + copy.sessions).allSatisfy { $0.terminal.backgroundOpacity == 1 })
        precondition(copy.browser != nil && copy.browserWidth == 275 && copy.tab.title == "Build")
        precondition(session.item(withTitle: "New Tab")?.target === copy)
        other.close()
        settle()
        precondition(delegate.windows.count == 1 && session.item(withTitle: "New Tab")?.target === view)
        view.toggleBrowser()
        view.closeTab()
        settle()
        precondition(view.shell.terminal === term)
        print("Paste checks, tab reopening, workspace restore and multi-window routing verified")
        term.terminate()
        print("PTY, command execution, focus and working directory verified")
        exit(0)
    }
#endif
