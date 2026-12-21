import AppKit

// This panel is a sheet only while choosing an action. The terminal keeps
// running, and the selected action runs after focus returns to the session.
final class Picker: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Choice {
        let title: String
        let action: () -> Void
        init(_ title: String, _ action: @escaping () -> Void) {
            self.title = title
            self.action = action
        }
    }
    let panel = NSPanel(
        contentRect: R(x: 0, y: 0, width: 510, height: 310), styleMask: [.titled], backing: .buffered,
        defer: false)
    let field = NSSearchField(frame: R(x: 14, y: 264, width: 482, height: 30))
    let table = NSTableView()
    let choices: [Choice]
    var results: [Choice] = []

    init(_ title: String, choices: [Choice]) {
        self.choices = choices
        super.init()
        panel.title = title
        panel.appearance = displayAppearance
        panel.backgroundColor = screenColor
        field.placeholderString = title
        field.font = displayFont(15)
        field.delegate = self
        panel.contentView?.addSubview(field)
        let scroll = NSScrollView(frame: R(x: 14, y: 12, width: 482, height: 242))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = screenColor
        table.headerView = nil
        table.rowHeight = 28
        table.selectionHighlightStyle = .regular
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("choice"))
        column.width = 463
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(accept)
        scroll.documentView = table
        panel.contentView?.addSubview(scroll)
        panel.initialFirstResponder = field
        filter()
    }

    func show(in window: NSWindow) {
        window.beginSheet(panel) { [self] result in
            let selection = table.selectedRow
            if result == .OK, results.indices.contains(selection) { results[selection].action() }
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { results.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: results[row].title)
        label.font = displayFont(14)
        label.textColor = brightInk
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = results[row].title
        return label
    }
    func controlTextDidChange(_ notification: Notification) { filter() }
    func filter() {
        let query = field.stringValue.lowercased()
        results = choices.filter { choice in
            var rest = choice.title.lowercased()[...]
            for char in query {
                guard let i = rest.firstIndex(of: char) else { return false }
                rest = rest[rest.index(after: i)...]
            }
            return true
        }
        table.reloadData()
        move(to: 0)
    }
    func move(to index: Int) {
        guard !results.isEmpty else {
            table.deselectAll(nil)
            return
        }
        let row = max(0, min(results.count - 1, index))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }
    @objc func accept() {
        if results.indices.contains(table.selectedRow) { panel.sheetParent?.endSheet(panel, returnCode: .OK) }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(to: table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): move(to: table.selectedRow - 1)
        case #selector(NSResponder.insertNewline(_:)): accept()
        case #selector(NSResponder.cancelOperation(_:)):
            panel.sheetParent?.endSheet(panel, returnCode: .cancel)
        default: return false
        }
        return true
    }
}

extension Console {
    @objc func commands() {
        guard let window else { return }
        let entries: [Picker.Choice] = [session, edit, viewMenu].flatMap { group in
            group.items.compactMap { item -> Picker.Choice? in
                guard let action = item.action, item.target === self, action != #selector(commands) else {
                    return nil
                }
                return Picker.Choice(item.title) { NSApp.sendAction(action, to: self, from: item) }
            }
        }
        Picker("Command Palette", choices: entries).show(in: window)
    }

    @objc func chooseFolder() {
        guard let window else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.prompt = "Open in New Tab"
        picker.directoryURL = URL(fileURLWithPath: shell.directory)
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { self.openTab(url.path) }
        }
    }

    @objc func projects() {
        guard let window else { return }
        shell.updateDirectory()
        var paths = UserDefaults.standard.stringArray(forKey: "recent") ?? []
        let current = URL(fileURLWithPath: shell.directory, isDirectory: true)
        let roots = [
            current, current.deletingLastPathComponent(),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/Code"),
        ]
        for root in roots where root.path != "/" && root.path != "/Users" {
            let children =
                (try? FileManager.default.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles])) ?? []
            paths += children.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
            .map(\.path).sorted()
        }
        var seen = Set<String>()
        var choices = [Picker.Choice("Choose another folder…") { self.chooseFolder() }]
        for path in paths where seen.insert(path).inserted && FileManager.default.fileExists(atPath: path) {
            let label = (path as NSString).abbreviatingWithTildeInPath
            choices.append(Picker.Choice(label) { self.openTab(path) })
        }
        Picker("Open Project", choices: choices).show(in: window)
    }

    @objc func connections() {
        guard let window else { return }
        let config = (try? String(contentsOfFile: NSHomeDirectory() + "/.ssh/config", encoding: .utf8)) ?? ""
        var names = Set<String>()
        for line in config.split(whereSeparator: \.isNewline) {
            let words = line.prefix(while: { $0 != "#" }).split(whereSeparator: {
                $0.isWhitespace || $0 == "="
            })
            guard words.first?.lowercased() == "host" else { continue }
            for word in words.dropFirst()
            where word.range(of: "^[A-Za-z0-9_][A-Za-z0-9._-]*$", options: .regularExpression) != nil {
                names.insert(String(word))
            }
        }
        // Populate the line only. The user always reviews and presses Return.
        let choices = ([""] + names.sorted()).map { name in
            Picker.Choice(name.isEmpty ? "Enter SSH destination…" : name) {
                self.openTab(NSHomeDirectory())
                self.shell.terminal.send(txt: "ssh " + name)
            }
        }
        Picker("SSH Hosts", choices: choices).show(in: window)
    }

    @objc func jumpToPrompt(_ sender: NSMenuItem) {
        let term = shell.terminal
        let row = sender.tag < 0 ? term.previousSemanticPromptRow() : term.nextSemanticPromptRow()
        if let row { term.scrollTo(row: row) } else if sender.tag > 0 { term.scroll(toPosition: 1) }
    }

    @objc func selectOutput() {
        if !shell.terminal.selectSemanticCommandOutput() { NSSound.beep() }
    }
    @objc func reveal() {
        shell.updateDirectory()
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: shell.directory)
    }
}
