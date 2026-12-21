import AppKit
import SwiftTerm

#if SHELL_CHECK
    func checkShell(_ view: Console) {
        let status = GitStatus(":main:23:15:2402:0")
        precondition(status?.changes == "23  +2402 −0  ?15")
        precondition(GitStatus(":main:0:0:0:0")?.changes == "")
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
        let shellPID = term.process.shellPid
        // SwiftTerm round-trips colors through 16-bit components.
        func matches(_ color: NSColor, _ expected: NSColor) -> Bool {
            guard let rgb = color.usingColorSpace(.sRGB) else { return false }
            return abs(rgb.redComponent - expected.redComponent) <= 1.0 / 65535
                && abs(rgb.greenComponent - expected.greenComponent) <= 1.0 / 65535
                && abs(rgb.blueComponent - expected.blueComponent) <= 1.0 / 65535
        }
        precondition(matches(term.nativeBackgroundColor, screenColor))
        precondition(matches(term.nativeForegroundColor, inkColor))
        precondition(view.window?.appearance?.name == .darkAqua)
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
        view.newTab()
        settle()
        precondition(view.tabs.count == 2 && view.shell.directory == "/private/tmp")
        let second = view.shell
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
        precondition(list.numberOfRows == 1)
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
