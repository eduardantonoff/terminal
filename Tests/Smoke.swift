import AppKit
import SwiftUI
import SwiftTerm

#if SHELL_CHECK
    private func checkSaturnKeychain() throws {
        let store = CredentialStore(
            service: "local.lumen.console.saturn.test." + UUID().uuidString, account: "test", label: "test")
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
        try store.remove()  // Simulate a second helper with no Keychain access.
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

    private func checkConnections(_ view: Console) {
        let width = view.shellFrame.width
        let height = view.shellFrame.height
        view.toggleConnections()
        view.layoutSubtreeIfNeeded()
        precondition(view.shellFrame.width < width && view.snapshot().connections == true)
        let panel = view.connections!
        MainActor.assumeIsolated { checkCodexPane(panel, window: view.window!) }
        MainActor.assumeIsolated { checkFeishuSidebar(panel, window: view.window!) }
        let meters = panel.subviews.compactMap { $0 as? LocalMeters }.first!
        let cpu = panel.subviews.compactMap { $0 as? NSHostingView<SidebarHeading> }
            .first { $0.rootView.title == "CPU" }!
        precondition(!cpu.isHidden && cpu.rootView.value != nil)
        precondition(cpu.frame.maxY + SidebarHeading.gap == meters.frame.minY)
        let scroll = panel.subviews.compactMap { $0 as? NSScrollView }.first!
        precondition(!scroll.hasVerticalScroller && !scroll.hasHorizontalScroller)
        precondition(meters.frame.maxY == panel.bounds.maxY && scroll.frame.maxY < meters.frame.minY)
        view.toggleBrowser()
        view.layoutSubtreeIfNeeded()
        precondition(view.shellFrame.height == height && view.bounds.height - height <= 60)
        precondition(
            view.browser!.frame.maxX < view.shellFrame.minX && view.shellFrame.maxX < view.connections!.frame.minX)
        view.toggleBrowser()
        view.toggleConnections()
        view.layoutSubtreeIfNeeded()
        precondition(view.shellFrame.width == width && view.snapshot().connections == nil)
        print("Connections layout, SSH aliases, remote GPU and disk readings verified")
    }

    func checkShell(_ view: Console) {
        if ProcessInfo.processInfo.environment["LUMEN_TEST_KEYCHAIN"] == "1" {
            try! checkSaturnKeychain()
        }
        try! checkCore()
        checkConnections(view)
        var history = CPUHistory()
        func ticks(_ n: UInt32) -> host_cpu_load_info_data_t {
            host_cpu_load_info_data_t(cpu_ticks: (3 * n, 0, 7 * n, 0))
        }
        for i in 0...75 { history.record(ticks(UInt32(i)), at: Double(i)) }
        precondition(history.samples.first?.time == 15 && history.samples.count == 61)
        history.record(nil, at: 76)
        precondition(history.samples.first?.time == 16 && history.current == 0.3)
        history.record(ticks(77), at: 77)
        precondition(history.samples.last?.time == 77 && history.samples.last?.usage == 0.3)
        history.record(ticks(77), at: 78)
        precondition(history.samples.last?.time == 77)
        history.record(ticks(90), at: 90)
        precondition(history.samples.first?.time == 30 && history.samples.last?.time == 77 && history.current == nil)
        history.record(ticks(91), at: 91)
        precondition(history.samples.last?.time == 91)
        history.record(ticks(160), at: 160)
        precondition(history.samples.isEmpty)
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
        let indicator = term.subviews.first { $0.identifier?.rawValue == "SwiftTermOverlayScrollerIndicator" }!
        let scroller = term.subviews.compactMap { $0 as? NSScroller }.first!
        // The test window runs behind other apps. SwiftTerm applies knob state on a render tick.
        term.suspendsRenderingWhenNotVisible = false
        term.send(txt: " repeat 160 print scrollback; echo SCROLLED-$((3*4))\r")
        waitFor("SCROLLED-12")
        term.scrollUp(lines: 1)
        let ready = Date().addingTimeInterval(3)
        while !scroller.isEnabled && Date() < ready { settle(0.05) }
        precondition(term.canScroll, "Expected terminal scrollback")
        precondition(scroller.isEnabled, "Expected a rendered scrollable frame")
        let width = term.bounds.width
        term.pageUp()
        precondition(term.scrollPosition < 1, "Page Up did not scroll")
        precondition(indicator.isHidden && scroller.isHidden, "Terminal scrollbar appeared during Page Up")
        precondition(term.bounds.width == width)
        term.scroll(toPosition: 1)
        precondition(indicator.isHidden && scroller.isHidden && term.scrollPosition == 1)
        term.suspendsRenderingWhenNotVisible = true
        print("Terminal scrollback without visible scrollbars verified")
        term.send(
            txt:
                " test -t 0 && test -n \"$PROMPT\" && test -z \"$RPROMPT$ZDOTDIR\" && cd /private/tmp && echo LUMEN-$((6*7))\r"
        )
        waitFor("LUMEN-42")
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        var sample: SystemStats?
        SystemStats.request { sample = $0 }
        let limit = Date().addingTimeInterval(3)
        while sample == nil && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        guard let stats = sample else { fatalError("Timed out waiting for meters") }
        precondition(stats.cpu.map { (0...1).contains($0) } == true)
        precondition(view.connections == nil && stats.history.samples.count >= 2)
        precondition(stats.ramUsedBytes.map { $0 > 0 && $0 <= ProcessInfo.processInfo.physicalMemory } == true)
        precondition(stats.diskFreeBytes.map { $0 >= 0 } == true)
        print("Live CPU, RAM and disk readings verified")
        precondition(view.window?.firstResponder === term)
        // Exercise the real ZLE command and waiting overlay without an API request.
        term.send(txt: " _saturn_request() { sleep 8; }\r")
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
            let trace = term.layer?.sublayers?.last { $0.name == "lumen.cursorTrace" }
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
            window.sendEvent(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: chars,
                    charactersIgnoringModifiers: chars,
                    isARepeat: false, keyCode: code)!)
        }
        func checkPanel(_ panel: DockPanel) {
            view.layoutSubtreeIfNeeded()
            let host: NSView = view.previewView ?? view.shell
            let area = view.convert(host.bounds, from: host)
            let rect = view.convert(panel.bounds, from: panel)
            precondition(!panel.isHidden && area.contains(rect))
            precondition(
                abs(rect.midX - area.midX) <= 0.5 && abs(rect.maxY - area.maxY + FooterGrid.bottomInset) <= 0.5)
            precondition(abs(rect.width - DockStyle.panelWidth(area.width)) <= 0.5)
        }
        let findItem = NSMenuItem()
        findItem.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        view.projects()
        checkPanel(view.picker!)
        view.find(findItem)
        settle(0.15)
        precondition(view.picker == nil)
        checkPanel(term.searchBar!)
        precondition(
            TestEnvironment.find.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == "EDIT-23")
        view.commands()
        precondition(term.searchBar!.isHidden)
        let actions = view.picker!
        checkPanel(actions)
        let fieldFrame = actions.field.frame
        let slots = actions.list.subviews.map(\.frame)
        press(125, "\u{f701}")
        precondition(actions.count.stringValue.hasPrefix("2 / "))
        for _ in 0..<9 { press(125, "\u{f701}") }
        checkPanel(actions)
        precondition(actions.list.selected == 10 && actions.list.first == 8)
        precondition(actions.field.frame == fieldFrame && actions.list.subviews.map(\.frame) == slots)
        for _ in 0..<11 { press(126, "\u{f700}") }
        precondition(actions.list.selected == actions.list.items.count - 1)
        press(125, "\u{f701}")
        precondition(actions.list.first == 0 && actions.list.selected == 0)
        press(53, "\u{1b}")
        precondition(view.picker == nil && window.firstResponder === term)
        print("Project, action and find panels share placement and restore focus")
        term.send(txt: "\u{c}ls")
        settle(0.65)
        precondition(menu.choices.prefix(4).map(\.title) == ["ls", "ls -la", "ls -lh", "ls -lt"])
        func checkDock() {
            view.layoutSubtreeIfNeeded()
            let pane = view.shell
            precondition(!menu.isHidden && pane.bounds.contains(menu.frame))
            precondition(abs(menu.frame.midX - pane.bounds.midX) <= 0.5)
            let rows = MainActor.assumeIsolated { term.promptRowsFrame()! }
            precondition(!menu.frame.intersects(pane.convert(rows, from: term)))
        }
        checkDock()
        precondition(
            menu.frame.minY == FooterGrid.bottomInset
                && menu.frame.height == 2 * (FooterGrid.lastCenter + FooterGrid.pitch))
        view.toggleConnections()
        checkDock()
        view.toggleBrowser()
        checkDock()
        view.toggleConnections()
        checkDock()
        view.toggleBrowser()
        checkDock()
        for _ in 0..<3 { press(125, "\u{f701}") }
        precondition(menu.selected == 3)
        press(48, "\t")
        waitFor("ls -lt")
        term.send(txt: "\u{15} repeat 100 print row; echo END-$((6*9))\r")
        waitFor("END-54")
        term.send(txt: "git di")
        settle(0.65)
        checkDock()
        precondition(menu.frame.minY > FooterGrid.bottomInset, "Menu \(menu.frame) should clear the bottom prompt")
        precondition(!menu.isHidden && menu.choices.first?.title == "diff")
        press(125, "\u{f701}")
        precondition(menu.selected == 1)
        press(126, "\u{f700}")
        press(48, "\t")
        settle(0.55)
        precondition(menu.choices.contains { $0.title == "--staged" })
        press(53, "\u{1b}")
        precondition(menu.isHidden)
        term.send(txt: "\u{15}git diff --st")
        settle(0.55)
        precondition(menu.choices.map(\.title) == ["--staged", "--stat"])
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
        let firstTextY = view.shellFrame.minY + 4
        func checkGap() {
            let indicators = sessionIndicators()
            precondition(indicators.count == 2)
            for dot in indicators {
                let y = view.convertFromLayer(dot.position).y
                precondition(abs(y - (firstTextY - y)) < 0.5)
            }
        }
        checkGap()
        view.usesSystemTitlebar = true
        checkGap()
        view.usesSystemTitlebar = false
        checkGap()
        print("Session indicators centered at \(firstTextY / 2) pt in both titlebar modes")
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
        view.renameTab()
        checkPanel(view.picker!)
        press(53, "\u{1b}")
        precondition(window.firstResponder === view.shell.terminal)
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
        precondition(!view.browser!.subviews.contains { $0 is NSButton })
        let fileFrame = list.enclosingScrollView!.frame
        precondition(list.enclosingScrollView?.hasVerticalScroller == false)
        precondition(list.enclosingScrollView?.hasHorizontalScroller == false)
        precondition(fileFrame.minY == 0 && fileFrame.height == view.browser!.bounds.height)
        func expectRows(_ count: Int, line: UInt = #line) {
            let deadline = Date().addingTimeInterval(3)
            while list.numberOfRows != count && Date() < deadline { settle(0.05) }
            precondition(list.numberOfRows == count, "Expected \(count) rows, got \(list.numberOfRows)", line: line)
        }
        expectRows(1)
        let child = folder.appendingPathComponent("nested.txt")
        try! Data().write(to: child)
        let node = list.item(atRow: 0)!
        list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        view.browser!.clickItem(at: 0)
        expectRows(2)
        settle(0.5)
        view.browser!.clickItem(at: 0)
        expectRows(1)
        view.browser!.clickItem(at: 0)
        precondition(list.numberOfRows == 2)
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let childRow = list.rowView(atRow: 1, makeIfNecessary: true) as! BrowserRow
        precondition(childRow.activeGuide == 0)
        list.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        precondition(childRow.activeGuide == 0)
        list.deselectAll(nil)
        precondition(childRow.activeGuide == nil)
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let originalBrowser = view.browser!
        view.openTab(folder.path)
        settle()
        precondition(view.browser !== originalBrowser && originalBrowser.isHidden)
        let added = folder.appendingPathComponent("background.txt")
        try! Data().write(to: added)
        settle()
        view.select(0)
        // No run-loop turn or filesystem round trip before the cached tree is usable.
        precondition(view.browser === originalBrowser && window.firstResponder === term)
        precondition(list.isItemExpanded(node) && list.selectedRow == 1 && list.numberOfRows == 2)
        expectRows(3)
        view.select(1)
        view.closeTab()
        precondition(view.browser === originalBrowser && list.numberOfRows == 3)
        try! FileManager.default.removeItem(at: added)
        expectRows(2)
        print("Immediate tab restore, browser selection and background changes verified")
        try! FileManager.default.removeItem(at: child)
        expectRows(1)
        list.collapseItem(node)
        let external = fixture.appendingPathComponent("snippet.py")
        try! Data("# %%\nx = 1\n".utf8).write(to: external)
        expectRows(2)
        list.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let returnKey = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
        list.keyDown(with: returnKey)
        settle()
        let viewer = view.previewView as! SourceViewer
        precondition(view.tab.root.alphaValue == 0 && !viewer.drawsBackground)
        precondition(viewer.loaded && !viewer.text.isEditable && viewer.text.isSelectable)
        precondition(viewer.text.string == "# %%\nx = 1\n")
        let ruler = viewer.verticalRulerView!
        precondition(viewer.contentView.frame.minX >= ruler.frame.maxX)
        let gutter = ruler.bitmapImageRepForCachingDisplay(in: ruler.bounds)!
        ruler.cacheDisplay(in: ruler.bounds, to: gutter)
        precondition(!ruler.isOpaque && gutter.colorAt(x: 1, y: 1)?.alphaComponent == 0)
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
        let panel = view.picker as! ProjectSearch
        func query(_ value: String) {
            panel.field.stringValue = value
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        query("x = 1")
        let searchFrame = panel.frame
        settle(0.6)
        precondition(panel.list.items.count == 1 && panel.frame == searchFrame)
        query("missing result")
        window.sendEvent(returnKey)
        precondition(view.previewView == nil && panel.list.pending && panel.frame == searchFrame)
        query("x = 1")
        settle(0.6)
        precondition(!panel.list.pending && panel.frame == searchFrame)
        window.sendEvent(returnKey)
        settle()
        let match = view.previewView as! SourceViewer
        checkPanel(panel)
        precondition(match.text.selectedRange() == NSRange(location: 5, length: 5))
        let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!
        window.sendEvent(escape)
        settle()
        precondition(view.picker == nil && list.selectedRow == 1 && view.previewView === match)
        view.find(findItem)
        checkPanel(match.searchBar!)
        let find = match.searchBar!
        press(49, " ")
        settle()
        press(125, "\u{f701}")
        precondition(find.count.stringValue == "2 / 3")
        press(126, "\u{f700}")
        precondition(find.count.stringValue == "1 / 3")
        window.sendEvent(escape)
        precondition(match.searchBar == nil && view.previewView === match)
        window.sendEvent(escape)
        precondition(view.previewView == nil && window.firstResponder === term)
        print("Project search, Return, selected match, Escape and file reveal verified")
        print("Read-only Python preview, terminal focus and browser refresh verified")
        let longText = String(repeating: "x = 2\n", count: 5000) + "end"
        try! Data(longText.utf8).write(to: external, options: .atomic)
        view.showFile(BrowserEntry(url: external, folder: false, change: Change()), repository: nil)
        settle(0.7)
        let large = view.previewView as! SourceViewer
        precondition(!large.hasVerticalScroller && !large.hasHorizontalScroller)
        // Only the line-number ruler at the left should take space.
        precondition(large.contentView.frame.maxX == large.bounds.maxX, "\(large.contentView.frame) \(large.bounds)")
        precondition(large.text.string == longText)
        precondition(large.text.frame.height > 75000)
        let wheel = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -80, wheel2: 0, wheel3: 0)!
        let beforeScroll = large.contentView.bounds.minY
        large.scrollWheel(with: NSEvent(cgEvent: wheel)!)
        settle(0.1)
        precondition(large.contentView.bounds.minY > beforeScroll, "Scroll wheel did not move the file")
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
        let suite = "lumen-recovery-test-" + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        store.set(Data("damaged".utf8), forKey: "windows")
        store.set(try! JSONEncoder().encode([saved]), forKey: "previousWindows")
        precondition(Workspace.recover(from: store) == [saved])
        store.removePersistentDomain(forName: suite)
        let persistent = PaneLayout.persistent("/private/tmp", "my-work")
        let restoredPane = persistent.build(in: view) as! Shell
        precondition(restoredPane.reattachOnly && restoredPane.paneLayout == persistent)
        precondition(!Shell.validSessionName("-invalid") && !Shell.validSessionName("abc\n"))
        delegate.willSleep(Notification(name: NSWorkspace.willSleepNotification))
        delegate.didWake(Notification(name: NSWorkspace.didWakeNotification))
        precondition(view.shell.running && view.snapshot() == saved)
        print("Backup recovery, persistent layout and wake reconciliation verified")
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
