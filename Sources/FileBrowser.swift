import AppKit
import Quartz

extension Console {
    @objc func toggleBrowser() {
        if let browser {
            browser.removeFromSuperview()
            self.browser = nil
            shell.focus()
        } else {
            let panel = FileBrowser(console: self)
            browser = panel
            addSubview(panel)
            panel.sync()
        }
        needsLayout = true
    }

    @objc func toggleHidden() {
        if browser == nil { toggleBrowser() }
        browser?.toggleHidden()
    }
}

private final class BrowserRow: NSTableRowView {
    var hover = false { didSet { needsDisplay = true } }
    override func drawBackground(in dirtyRect: NSRect) {
        if hover {
            inkColor.withAlphaComponent(0.07).setFill()
            bounds.fill()
        }
    }
    override func drawSelection(in dirtyRect: NSRect) {
        inkColor.withAlphaComponent(0.17).setFill()
        bounds.fill()
        brightInk.setFill()
        R(x: 0, y: 0, width: 2, height: bounds.height).fill()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner as? BrowserRow === self }.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
}

private final class BrowserOutline: NSOutlineView, QLPreviewPanelDataSource {
    weak var browser: FileBrowser?
    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= 0 {
            selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
        return browser?.contextMenu()
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: browser?.preview()
        case 36: browser?.openItem()
        case 53: browser?.console?.shell.focus()
        default: super.keyDown(with: event)
        }
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { browser?.liveURL == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        browser?.liveURL as NSURL?
    }
}

private final class BrowserGrip: NSView {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDragged(with event: NSEvent) {
        guard let console = superview?.superview as? Console else { return }
        console.browserWidth = min(440, max(180, console.convert(event.locationInWindow, from: nil).x - 24))
        console.needsLayout = true
    }
}

final class FileBrowser: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    override var isFlipped: Bool { true }
    weak var console: Console?
    private let tree = BrowserOutline()
    private let scroll = NSScrollView()
    private let grip = BrowserGrip()
    private let title = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private var controls = [NSButton]()
    private var root: URL?
    private var expanded = Set<URL>()
    private var showsHidden = false
    private var snapshot: BrowserTree?
    private var nodes = [URL: BrowserEntry]()
    private var items = [URL: NSURL]()
    private var loading = false
    private var pending = false
    private var restoring = false
    private var nextPoll = Date.distantPast

    init(console: Console) {
        self.console = console
        super.init(frame: .zero)
        appearance = displayAppearance
        title.font = displayFont(14, bold: true)
        title.textColor = brightInk
        title.lineBreakMode = .byTruncatingMiddle
        message.font = displayFont(12)
        message.textColor = inkColor
        addSubview(title)
        addSubview(grip)
        addSubview(scroll)
        addSubview(message)
        for (symbol, tip, action) in [
            ("arrow-up", "Go to parent folder", #selector(parentFolder)),
            ("eye", "Toggle hidden files (⇧⌘.)", #selector(toggleHidden)),
            ("refresh-cw", "Refresh", #selector(reload)),
        ] {
            let button = NSButton(image: Self.icon(symbol), target: self, action: action)
            button.isBordered = false
            button.contentTintColor = inkColor
            button.toolTip = tip
            button.setAccessibilityLabel(tip)
            button.imageScaling = .scaleNone
            controls.append(button)
            addSubview(button)
        }
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.browser = self
        tree.headerView = nil
        tree.style = .plain
        tree.backgroundColor = .clear
        tree.rowHeight = 27
        tree.indentationPerLevel = 14
        tree.intercellSpacing = .zero
        tree.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tree.delegate = self
        tree.dataSource = self
        tree.target = self
        tree.doubleAction = #selector(doubleClick)
        tree.setAccessibilityLabel("Project files")
        tree.setDraggingSourceOperationMask(.copy, forLocal: true)
        tree.setDraggingSourceOperationMask(.copy, forLocal: false)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = tree
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let w = bounds.width - 14
        grip.frame = R(x: bounds.width - 9, y: 0, width: 9, height: bounds.height)
        for (i, x) in [CGFloat(0), w - 54, w - 27].enumerated() {
            controls[i].frame = R(x: x, y: 0, width: 27, height: 29)
        }
        title.frame = R(x: 32, y: 5, width: max(0, w - 90), height: 21)
        scroll.frame = R(x: 0, y: 38, width: max(0, w), height: max(0, bounds.height - 38))
        message.frame = R(x: 6, y: 45, width: max(0, w - 12), height: 85)
        tree.sizeLastColumnToFit()
    }

    func sync() {
        guard let console, !console.tabs.isEmpty else { return }
        let shell = console.shell
        let url = shell.remote ? nil : URL(fileURLWithPath: shell.directory, isDirectory: true)
        if root != url || title.stringValue.isEmpty {
            root = url
            title.stringValue = url?.lastPathComponent ?? "Remote"
            title.toolTip = url?.path
            controls.forEach { $0.isEnabled = url != nil }
            controls[0].isEnabled = url != nil && url?.path != "/"
            expanded.removeAll()
            snapshot = nil
            nodes.removeAll()
            items.removeAll()
            tree.deselectAll(nil)
            tree.reloadData()
            scroll.contentView.scroll(to: .zero)
            message.stringValue = url == nil ? "Local files unavailable in remote sessions." : ""
            message.isHidden = false
            reload()
        } else if Date() >= nextPoll && !loading {
            reload()
        }
    }
    @objc func toggleHidden() {
        showsHidden.toggle()
        controls[1].image = Self.icon(showsHidden ? "eye-off" : "eye")
        reload()
    }
    @objc private func reload() {
        guard let root else { return }
        guard !loading else {
            pending = true
            return
        }
        loading = true
        let folders = expanded
        let showHidden = showsHidden
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = BrowserTree(root: root, expanded: folders, hidden: showHidden)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loading = false
                self.nextPoll = Date().addingTimeInterval(8)
                if self.pending {
                    self.pending = false
                    self.reload()
                    return
                }
                guard self.root == root, self.snapshot != data else { return }
                self.apply(data, root: root)
            }
        }
    }

    private func apply(_ data: BrowserTree, root: URL) {
        let selection = selected?.url
        let origin = scroll.contentView.bounds.origin
        restoring = true
        defer { restoring = false }
        snapshot = data
        nodes.removeAll(keepingCapacity: true)
        for entries in data.children.values {
            for entry in entries { nodes[entry.url] = entry }
        }
        items = nodes.mapValues { $0.url as NSURL }
        expanded = expanded.filter { nodes[$0]?.folder == true }
        tree.reloadData()
        for url in expanded.sorted(by: { $0.path.count < $1.path.count }) {
            if let item = items[url], tree.row(forItem: item) >= 0 { tree.expandItem(item) }
        }
        if let selection, let item = items[selection], tree.row(forItem: item) >= 0 {
            tree.selectRowIndexes(IndexSet(integer: tree.row(forItem: item)), byExtendingSelection: false)
        } else {
            tree.deselectAll(nil)
        }
        scroll.contentView.scroll(to: origin)
        message.isHidden = tree.numberOfRows > 0
        message.stringValue = data.errors[root] ?? "Empty folder"
    }
    private func entries(_ item: Any?) -> [BrowserEntry] {
        guard let dir = (item as? URL) ?? root else { return [] }
        return snapshot?.children[dir] ?? []
    }
    func outlineView(_ view: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { entries(item).count }
    func outlineView(_ view: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        items[entries(item)[index].url]!
    }
    func outlineView(_ view: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let url = item as? URL else { return false }
        return nodes[url]?.folder == true
    }
    func outlineView(_ view: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let url = item as? URL, nodes[url]?.deleted == false else { return nil }
        return url as NSURL
    }
    func outlineViewItemDidExpand(_ notification: Notification) { expansion(notification, true) }
    func outlineViewItemDidCollapse(_ notification: Notification) { expansion(notification, false) }
    private func expansion(_ note: Notification, _ open: Bool) {
        guard !restoring, let url = note.userInfo?["NSObject"] as? URL else { return }
        if open {
            expanded.insert(url)
        } else {
            expanded = expanded.filter { $0 != url && !$0.path.hasPrefix(url.path + "/") }
        }
        if let item = items[url], tree.row(forItem: item) >= 0,
            let cell = tree.view(atColumn: 0, row: tree.row(forItem: item), makeIfNecessary: false)
                as? NSTableCellView
        {
            cell.imageView?.image = Self.icon(open ? "folder-open" : "folder")
        }
        reload()
    }
    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { BrowserRow() }
    private static var icons = [String: NSImage]()
    private static func icon(_ name: String) -> NSImage {
        if let cached = icons[name] { return cached }
        let image =
            Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "BrowserIcons")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage(
                systemSymbolName: name.hasPrefix("folder") ? "folder" : "doc", accessibilityDescription: nil)!
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        icons[name] = image
        return image
    }
    private static let types = [
        "py": "python", "ts": "typescript", "js": "javascript", "mjs": "javascript", "jsx": "react",
        "tsx": "react",
        "sh": "shell", "zsh": "shell", "bash": "shell", "rs": "rust", "md": "markdown", "rb": "ruby",
        "kt": "kotlin",
        "h": "c", "hpp": "cpp", "scss": "sass", "yml": "file-text", "yaml": "file-text", "txt": "file-text",
        "jpg": "file-image", "jpeg": "file-image", "png": "file-image", "svg": "file-image",
        "gif": "file-image",
        "zip": "file-archive", "gz": "file-archive", "tar": "file-archive", "pdf": "file-text",
    ]
    private func symbol(_ url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if name.hasPrefix("dockerfile") { return "docker" }
        if name.hasPrefix(".git") { return "git" }
        if let icon = Self.types[ext] { return icon }
        return ["swift", "lua", "java", "c", "cpp", "go", "vue", "html", "css", "sass", "xml", "json", "php"]
            .contains(ext) ? ext : "file"
    }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let url = item as? URL, let node = nodes[url] else { return nil }
        let cell = NSTableCellView(frame: R(x: 0, y: 0, width: 200, height: 27))
        let image = NSImageView(
            image: Self.icon(
                node.folder ? (view.isItemExpanded(item) ? "folder-open" : "folder") : symbol(url)))
        image.frame = R(x: 3, y: 5, width: 16, height: 16)
        image.contentTintColor = node.folder ? inkColor : brightInk.withAlphaComponent(0.86)
        let label = NSTextField(labelWithString: url.lastPathComponent)
        label.font = displayFont(13, bold: node.folder)
        label.textColor = node.folder ? brightInk : inkColor.withAlphaComponent(node.deleted ? 0.45 : 0.94)
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = R(x: 25, y: 4, width: node.status.isEmpty ? 171 : 149, height: 19)
        label.autoresizingMask = [.width]
        cell.addSubview(image)
        cell.addSubview(label)
        cell.imageView = image
        cell.textField = label
        cell.toolTip = snapshot?.errors[url] ?? url.path
        if !node.status.isEmpty {
            let mark = NSTextField(labelWithString: node.status)
            mark.frame = R(x: 181, y: 4, width: 17, height: 18)
            mark.autoresizingMask = [.minXMargin]
            mark.font = displayFont(12, bold: true)
            mark.textColor = node.status == "A" ? brightInk : inkColor
            mark.toolTip = ["A": "Added or new", "M": "Modified", "D": "Deleted"][node.status]
            cell.addSubview(mark)
        }
        return cell
    }
    private var selected: BrowserEntry? {
        guard tree.selectedRow >= 0, let url = tree.item(atRow: tree.selectedRow) as? URL else { return nil }
        return nodes[url]
    }
    fileprivate var liveURL: URL? {
        guard let selected, !selected.deleted else { return nil }
        return selected.url
    }
    @objc private func parentFolder() {
        if let root { navigate(root.deletingLastPathComponent()) }
    }
    private func navigate(_ url: URL) {
        guard let shell = console?.shell, shell.atPrompt, !shell.remote,
            url.path.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            NSSound.beep()
            return
        }
        shell.focus()
        shell.terminal.send(txt: "_PROMPT_CD_" + Data(url.path.utf8).base64EncodedString() + "\u{1b}[99~")
    }
    @objc private func doubleClick() { if tree.clickedRow >= 0 { openItem() } }
    @objc fileprivate func openItem() {
        guard let url = liveURL else { return }
        if selected?.folder == true {
            navigate(url)
        } else if FileManager.default.isExecutableFile(atPath: url.path) {
            openWithEditor("com.apple.TextEdit")
        } else {
            NSWorkspace.shared.open(url)
        }
    }
    private func openWithEditor(_ id: String) {
        guard let url = liveURL, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        else { return }
        NSWorkspace.shared.open(
            [url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil)
    }
    @objc private func editor(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { openWithEditor(id) }
    }
    @objc fileprivate func preview() {
        guard liveURL != nil, let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        window?.makeFirstResponder(tree)
        panel.makeKeyAndOrderFront(nil)
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        if !restoring, QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true {
            QLPreviewPanel.shared()?.reloadData()
        }
    }
    fileprivate func contextMenu() -> NSMenu? {
        guard root != nil else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ symbol: String) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        if let selected, !selected.folder, !selected.status.isEmpty {
            add("Show Git Diff", #selector(showDiff), "plus.forwardslash.minus")
        }
        if liveURL != nil {
            let folder = selected?.folder == true
            add(
                folder ? "Change Directory" : "Open", #selector(openItem),
                folder ? "terminal" : "arrow.up.forward.app")
            for (name, id) in [
                ("VS Code", "com.microsoft.VSCode"), ("Cursor", "com.todesktop.230313mzl4w4u92"),
            ] where NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
                add("Open in " + name, #selector(editor(_:)), "pencil")
                menu.items.last?.representedObject = id
            }
            add("Quick Look", #selector(preview), "eye")
            menu.addItem(.separator())
        }
        add("New File…", #selector(createFile), "doc.badge.plus")
        add("New Folder…", #selector(createFolder), "folder.badge.plus")
        add("Copy Path", #selector(copyPath), "doc.on.doc")
        if liveURL != nil {
            add("Rename…", #selector(rename), "pencil")
            menu.addItem(.separator())
            add("Move to Trash…", #selector(trash), "trash")
        }
        return menu
    }
    @objc private func showDiff() {
        guard let file = selected?.url, let window else { return }
        DiffViewer.open(file, in: window)
    }
    @objc private func copyPath() {
        guard let url = selected?.url ?? root else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }
    @objc private func createFile() { editName("New File") }
    @objc private func createFolder() { editName("New Folder", folder: true) }
    @objc private func rename() {
        if let url = liveURL { editName("Rename", original: url) }
    }
    private func editName(_ title: String, folder: Bool = false, original: URL? = nil) {
        guard
            let directory = original?.deletingLastPathComponent()
                ?? (selected?.folder == true ? liveURL : liveURL?.deletingLastPathComponent()) ?? root
        else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = directory.path
        let field = NSTextField(frame: R(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = original?.lastPathComponent ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: original == nil ? "Create" : "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
            name.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            NSAlert(error: CocoaError(.fileWriteInvalidFileName)).runModal()
            return
        }
        let url = directory.appendingPathComponent(name, isDirectory: folder)
        do {
            if let original {
                if original.path != url.path { try FileManager.default.moveItem(at: original, to: url) }
            } else if folder {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            } else {
                try Data().write(to: url, options: .withoutOverwriting)
            }
            if directory != root { expanded.insert(directory) }
            reload()
        } catch { NSAlert(error: error).runModal() }
    }
    @objc private func trash() {
        guard let url = liveURL else { return }
        let alert = NSAlert()
        alert.messageText = "Move “\(url.lastPathComponent)” to Trash?"
        alert.informativeText = url.path
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Move to Trash")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            reload()
        } catch { NSAlert(error: error).runModal() }
    }
}
