import AppKit

class Picker: DockPanel {
    struct Choice {
        let item: DockItem
        let action: () -> Void
        init(_ title: String, detail: String = "", emphasis: NSRange? = nil, action: @escaping () -> Void) {
            item = DockItem(title: title, detail: detail, emphasis: emphasis)
            self.action = action
        }
    }

    let list: DockList
    private var choices: [Choice]
    private var results = [Choice]()
    private var submitName: ((String) -> Void)?
    private var reservedRows: Int
    private var capped = false
    weak var console: Console?

    init(_ title: String, symbol: String, columns: DockList.Columns = .titles, choices: [Choice] = []) {
        self.choices = choices
        reservedRows = min(DockStyle.rows, choices.count)
        list = DockList(columns, label: title)
        super.init(title, symbol: symbol)
        list.onSelection = { [weak self] in self?.updateCount() }
        list.onAccept = { [weak self] _ in self?.accept() }
        addSubview(list)
    }
    required init?(coder: NSCoder) { fatalError() }

    convenience init(name: String, initial: String, submit: @escaping (String) -> Void) {
        self.init(name, symbol: "pencil")
        submitName = submit
        field.placeholderString = "Name…"
        field.stringValue = initial
        count.isHidden = true
    }

    func show(in console: Console) {
        console.picker?.dismiss()
        console.closeFind()
        self.console = console
        console.picker = self
        console.addSubview(self)
        filter()
        position()
        focusSearchField()
    }

    func dismiss(restore: Bool = true) {
        guard let console, console.picker === self else { return }
        console.picker = nil
        self.console = nil
        removeFromSuperview()
        if restore, !console.tabs.isEmpty {
            console.window?.makeFirstResponder(console.previewView?.focusTarget ?? console.shell.terminal)
        }
    }

    func position() {
        guard let console, !console.tabs.isEmpty else { return }
        let host: NSView = console.previewView ?? console.shell
        let area = console.convert(host.bounds, from: host).insetBy(dx: 0, dy: FooterGrid.bottomInset)
        let width = DockStyle.panelWidth(area.width)
        let row = list.columns.rowHeight(at: width)
        let padding = DockStyle.padding * 2
        let capacity = max(0, Int((area.height - queryHeight - padding) / row))
        let rows = min(reservedRows, capacity)
        let h = rows == 0 ? 0 : padding + row * CGFloat(rows)
        let height = queryHeight + h
        let next = R(x: area.midX - width / 2, y: area.maxY - height, width: width, height: height)
        if frame != next { frame = next }
        list.place(in: R(x: 0, y: 0, width: width, height: h), rows: rows)
    }

    // Populate disk-backed choices without dropping input typed during loading.
    func load(_ read: @escaping () -> [String], make: @escaping (String) -> Choice) {
        reservedRows = DockStyle.rows
        position()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let values = read()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.console != nil else { return }
                self.choices.insert(contentsOf: values.map(make), at: 0)
                self.filter()
            }
        }
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    func filter() {
        guard submitName == nil else { return }
        let query = field.stringValue.lowercased()
        let matches = choices.filter { choice in
            var rest = (choice.item.detail + "/" + choice.item.title).lowercased()[...]
            for char in query {
                guard let i = rest.firstIndex(of: char) else { return false }
                rest = rest[rest.index(after: i)...]
            }
            return true
        }
        display(matches)
    }

    // Reserve once, including the debounce interval. Previously displayed rows
    // stay visible but cannot be opened until the current query finishes.
    func beginSearch() {
        list.beginSearch()
        count.stringValue = "Searching…"
        if reservedRows != DockStyle.rows {
            reservedRows = DockStyle.rows
            position()
        }
    }

    func display(_ items: [Choice], status: String? = nil, capped: Bool = false) {
        results = items
        self.capped = capped
        list.replace(with: items.map(\.item))
        if items.isEmpty { count.stringValue = status ?? "0 / 0" } else { updateCount() }
    }

    private func updateCount() {
        count.stringValue = "\(list.selected + 1) / \(results.count)" + (capped ? "+" : "")
    }

    private func accept() {
        if let submitName {
            let name = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            dismiss()
            submitName(name)
        } else if !list.pending, results.indices.contains(list.selected) {
            choose(results[list.selected])
        }
    }

    func choose(_ item: Choice) {
        dismiss()
        item.action()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): list.move(1)
        case #selector(NSResponder.moveUp(_:)): list.move(-1)
        case #selector(NSResponder.insertNewline(_:)): accept()
        case #selector(NSResponder.cancelOperation(_:)): dismiss()
        default: return false
        }
        return true
    }
}

private extension NSMenuItem {
    var shortcut: String {
        guard !keyEquivalent.isEmpty else { return "" }
        let flags: [(NSEvent.ModifierFlags, String)] = [
            (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        let key =
            [
                String(UnicodeScalar(NSUpArrowFunctionKey)!): "↑", String(UnicodeScalar(NSDownArrowFunctionKey)!): "↓",
                "\u{7f}": "⌫",
            ][keyEquivalent] ?? keyEquivalent.uppercased()
        return flags.compactMap { keyEquivalentModifierMask.contains($0.0) ? $0.1 : nil }.joined() + key
    }
}

extension Console {
    @objc func commands() {
        guard window != nil else { return }
        let entries: [Picker.Choice] = [session, edit, viewMenu, profileMenu].flatMap { group in
            group.items.compactMap { item -> Picker.Choice? in
                guard let action = item.action, item.target === self, action != #selector(commands) else {
                    return nil
                }
                return Picker.Choice(item.title, detail: item.shortcut) { [weak self] in
                    guard let self else { return }
                    NSApp.sendAction(action, to: self, from: item)
                }
            }
        }
        Picker("Actions", symbol: "command", columns: .shortcuts, choices: entries).show(in: self)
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
        guard window != nil else { return }
        shell.updateDirectory()
        let recent = testing ? [] : (UserDefaults.standard.stringArray(forKey: "recent") ?? [])
        let picker = Picker(
            "Projects", symbol: "folder", columns: .details,
            choices: [
                .init("Choose another folder…", detail: "⌘O") { [weak self] in self?.chooseFolder() }
            ])
        picker.show(in: self)
        let directory = shell.directory
        picker.load({ Self.projectPaths(directory, recent: recent) }) { path in
            let url = URL(fileURLWithPath: path)
            let parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            return .init(url.lastPathComponent, detail: parent) { [weak self] in self?.openTab(path) }
        }
    }

    private static func projectPaths(_ directory: String, recent: [String]) -> [String] {
        var paths = recent
        let current = URL(fileURLWithPath: directory, isDirectory: true)
        let roots =
            testing
            ? [current]
            : [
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
        return paths.filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0) }
    }

    @objc func sshHosts() {
        guard window != nil else { return }
        func choice(_ name: String) -> Picker.Choice {
            .init(name.isEmpty ? "Enter SSH destination…" : name) { [weak self] in
                guard let self else { return }
                self.openTab(NSHomeDirectory())
                self.shell.terminal.send(txt: "ssh " + name)
            }
        }
        let picker = Picker("SSH", symbol: "terminal", choices: [choice("")])
        picker.show(in: self)
        picker.load({ ConnectionDirectory.load().hosts.map(\.name).sorted() }, make: choice)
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
