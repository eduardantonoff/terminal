import AppKit
import Quartz
import CoreServices

extension Console {
    @objc func toggleBrowser() {
        if let browser {
            browser.removeFromSuperview()
            self.browser = nil
            if let previewView { window?.makeFirstResponder(previewView.focusTarget) }
            else { shell.focus() }
        } else {
            let panel = FileBrowser(console: self)
            browser = panel
            addSubview(panel)
            panel.sync()
            if let previewView { panel.revealFile(previewView.file) }
        }
        needsLayout = true
    }

    @objc func toggleHidden() {
        if browser == nil { toggleBrowser() }
        browser?.toggleHidden()
    }
}

private final class BrowserCell: NSTableCellView {
    private let stats = NSTextField(labelWithString: "")
    var expanded = false { didSet { needsLayout = true } }

    func configure(_ change: Change, expanded: Bool) {
        self.expanded = expanded
        guard !change.status.isEmpty else { return }
        let text = NSMutableAttributedString()
        func append(_ value: String, alpha: CGFloat) {
            text.append(NSAttributedString(string: value, attributes: [
                .font: displayFont(10), .foregroundColor: inkColor.withAlphaComponent(alpha)]))
        }
        if change.added > 0 { append("+\(change.added) ", alpha: 0.88) }
        if change.removed > 0 { append("−\(change.removed) ", alpha: 0.7) }
        append(change.status, alpha: 1)
        stats.attributedStringValue = text
        stats.sizeToFit()
        addSubview(stats)
    }

    override func layout() {
        super.layout()
        stats.isHidden = expanded
        let width = expanded || stats.superview == nil ? 0 : stats.frame.width
        stats.setFrameOrigin(P(x: bounds.width - width, y: floor((bounds.height - stats.frame.height) / 2)))
        textField?.frame = R(x: 19, y: 4, width: max(0, bounds.width - 21 - width), height: 19)
    }
}

final class BrowserRow: NSTableRowView {
    var depth = 0
    var hover = false { didSet { needsDisplay = true } }
    override func drawBackground(in dirtyRect: NSRect) {
        inkColor.withAlphaComponent(0.11).setFill()
        for level in 0..<depth {
            R(x: CGFloat(level * 10 + 8), y: 0, width: 1, height: bounds.height).fill()
        }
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
        case 126 where event.modifierFlags.contains(.command): browser?.parentFolder()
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
    private let eye = NSButton()
    private(set) var search: ProjectSearch? {
        didSet {
            for item in [title, scroll, eye, message] as [NSView] {
                item.alphaValue = search == nil ? 1 : 0
            }
        }
    }
    private var reveal: URL?
    func startSearch() {
        guard let root, let console else { NSSound.beep(); return }
        if search == nil {
            let panel = ProjectSearch(console: console, root: root, includeHidden: showsHidden)
            search = panel
            addSubview(panel)
            panel.phosphorFade()
            needsLayout = true
        }
        search?.focus()
    }

    func endSearch() {
        search?.removeFromSuperview()
        search = nil
        guard let console else { return }
        if let preview = console.previewView {
            window?.makeFirstResponder(preview.focusTarget)
            revealFile(preview.file)
        } else { console.shell.focus() }
    }

    func revealFile(_ file: URL) {
        guard let root, file.pathComponents.starts(with: root.pathComponents) else { return }
        var dir = file.deletingLastPathComponent()
        while dir.pathComponents.count > root.pathComponents.count {
            expanded.insert(dir)
            dir.deleteLastPathComponent()
        }
        reveal = file
        if let snapshot, nodes[file] != nil {
            apply(snapshot, root: root)
        } else {
            reload()
        }
    }

    private var root: URL?
    private var expanded = Set<URL>()
    private var showsHidden = false
    private var snapshot: BrowserTree?
    private var nodes = [URL: BrowserEntry]()
    private var items = [URL: NSURL]()
    private var settled: BrowserTree?
    private var loading: BlockOperation?
    private var pendingPaths = Set<String>()
    private var needsRescan = false
    private weak var initialPreview: FilePreview?
    private var restoring = false
    private var watch: BrowserWatch?
    private var retryAfter = Date.distantPast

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
        eye.image = Self.icon("eye")
        eye.title = ""
        eye.target = self
        eye.action = #selector(toggleHidden)
        eye.isBordered = false
        eye.contentTintColor = inkColor
        eye.toolTip = "Toggle hidden files (⇧⌘.)"
        eye.setAccessibilityLabel("Show hidden files")
        eye.imageScaling = .scaleNone
        addSubview(eye)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.browser = self
        tree.headerView = nil
        tree.style = .plain
        tree.backgroundColor = .clear
        tree.rowHeight = 27
        tree.indentationPerLevel = 10
        tree.intercellSpacing = .zero
        tree.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tree.delegate = self
        tree.dataSource = self
        tree.target = self
        tree.action = #selector(clickFile)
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
        search?.frame = R(x: 0, y: 0, width: max(0, w), height: bounds.height)
        grip.frame = R(x: bounds.width - 9, y: 0, width: 9, height: bounds.height)
        eye.frame = R(x: w - 27, y: 0, width: 27, height: 29)
        title.frame = R(x: 6, y: 5, width: max(0, w - 38), height: 21)
        scroll.frame = R(x: 0, y: 38, width: max(0, w), height: max(0, bounds.height - 38))
        message.frame = R(x: 6, y: 45, width: max(0, w - 12), height: 85)
        tree.sizeLastColumnToFit()
    }

    func sync() {
        guard let console, !console.tabs.isEmpty else { return }
        let shell = console.shell
        let url = shell.remote ? nil : URL(fileURLWithPath: shell.directory, isDirectory: true)
        if root != url || title.stringValue.isEmpty {
            search?.removeFromSuperview()
            search = nil
            reveal = nil
            root = url
            title.stringValue = url?.lastPathComponent ?? "Remote"
            title.toolTip = url?.path
            watch = nil
            eye.isEnabled = url != nil
            expanded.removeAll()
            snapshot = nil
            settled = nil
            initialPreview = nil
            loading?.cancel()
            loading = nil
            pendingPaths.removeAll()
            needsRescan = false
            nodes.removeAll()
            items.removeAll()
            tree.deselectAll(nil)
            tree.reloadData()
            scroll.contentView.scroll(to: .zero)
            message.stringValue = url == nil ? "Local files unavailable in remote sessions." : ""
            message.isHidden = false
            reload()
        } else if watch == nil && loading == nil && Date() >= retryAfter {
            // Retry only if a volume could not start a stream.
            reload()
        }
    }
    @objc func toggleHidden() {
        if search != nil { endSearch() }
        showsHidden.toggle()
        settled = nil
        eye.setAccessibilityLabel(showsHidden ? "Hide hidden files" : "Show hidden files")
        eye.image = Self.icon(showsHidden ? "eye-off" : "eye")
        reload()
    }
    func reconcile() { changed([]) }

    private func changed(_ paths: [String]) {
        guard let watch, let snapshot, snapshot.requiresRefresh(paths) else { return }
        if paths.isEmpty || pendingPaths.count + paths.count > 512 { needsRescan = true }
        if !needsRescan { pendingPaths.formUnion(paths) }
        watch.schedule { [weak self] in self?.refreshChanges() }
    }

    private func refreshChanges() {
        guard loading == nil else { return }
        if needsRescan { reload() }
        else if !pendingPaths.isEmpty { reload(.events(pendingPaths)) }
    }

    private func reload(_ request: BrowserTree.Update = .full) {
        guard let root else { return }
        let previous = settled
        let folders = expanded
        let hidden = showsHidden
        let since = FSEventsGetCurrentEventId()
        // A new navigation supersedes an older request. Never lose an event
        // that the superseded request was responsible for processing.
        var update = request
        if loading != nil || previous == nil || needsRescan || (request == .expand && !pendingPaths.isEmpty) {
            update = .full
        }
        loading?.cancel()
        let work = BlockOperation()
        loading = work
        pendingPaths.removeAll()
        needsRescan = false
        let missing = folders.union([root]).subtracting(previous?.children.keys.map { $0 } ?? [])
        if !missing.isEmpty {
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak work] in
                guard work?.isCancelled == false else { return }
                let listing = BrowserTree(root: root, expanded: folders, hidden: hidden, previous: previous, update: .listing)
                DispatchQueue.main.async { [weak self, weak work] in
                    guard let self, let work, self.loading === work else { return }
                    self.apply(listing, root: root)
                }
            }
        }
        let mode = update
        work.addExecutionBlock { [weak self, weak work] in
            guard work?.isCancelled == false else { return }
            let data = BrowserTree(root: root, expanded: folders, hidden: hidden, previous: previous, update: mode)
            DispatchQueue.main.async { [weak self, weak work] in
                guard let self, let work, self.loading === work else { return }
                self.loading = nil
                let changed: ([String]) -> Void = { [weak self] paths in
                    guard let self, self.root == root else { return }
                    self.changed(paths)
                }
                if self.watch?.paths != data.watchPaths {
                    self.watch = BrowserWatch(paths: data.watchPaths, since: since, changed: changed)
                    self.retryAfter = Date().addingTimeInterval(5)
                }
                self.watch?.update(data, changed: changed)
                self.settled = data
                self.apply(data, root: root)
                if let viewer = self.initialPreview, self.console?.previewView === viewer,
                   let entry = self.nodes[viewer.file], entry.status == "M" {
                    self.console?.showFile(entry, repository: data.repository)
                }
                self.initialPreview = nil
                self.refreshChanges()
            }
        }
        DispatchQueue.global(qos: .utility).async { work.start() }
    }

    private func apply(_ data: BrowserTree, root: URL) {
        let previous = snapshot
        let changed = data.children.keys.filter { previous?.children[$0] != data.children[$0] }
        let removed = previous?.children.keys.filter { data.children[$0] == nil } ?? []
        snapshot = data
        guard !changed.isEmpty || !removed.isEmpty || reveal != nil || previous?.errors != data.errors else { return }
        let selection = reveal ?? selected?.url ?? console?.previewView?.file
        let origin = scroll.contentView.bounds.origin
        restoring = true
        defer { restoring = false }
        for folder in changed + removed {
            let kept = Set(data.children[folder]?.map(\.url) ?? [])
            for entry in previous?.children[folder] ?? [] {
                nodes[entry.url] = nil
                if !kept.contains(entry.url) { items[entry.url] = nil }
            }
        }
        for folder in changed {
            for entry in data.children[folder] ?? [] {
                nodes[entry.url] = entry
                if items[entry.url] == nil { items[entry.url] = entry.url as NSURL }
            }
        }
        expanded = expanded.filter { nodes[$0]?.folder == true }
        if changed.contains(root) || removed.contains(root) || previous == nil {
            tree.reloadData()
        } else {
            for folder in changed + removed {
                if let item = items[folder], tree.isItemExpanded(item) {
                    tree.reloadItem(item, reloadChildren: true)
                }
            }
        }
        for url in expanded.sorted(by: { $0.path.count < $1.path.count }) {
            if let item = items[url], tree.row(forItem: item) >= 0, !tree.isItemExpanded(item) { tree.expandItem(item) }
        }
        if let selection, let item = items[selection], tree.row(forItem: item) >= 0 {
            tree.selectRowIndexes(IndexSet(integer: tree.row(forItem: item)), byExtendingSelection: false)
        } else {
            tree.deselectAll(nil)
        }
        if let reveal, let item = items[reveal], tree.row(forItem: item) >= 0 {
            tree.scrollRowToVisible(tree.row(forItem: item))
        } else { scroll.contentView.scroll(to: origin) }
        reveal = nil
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
            (cell as? BrowserCell)?.expanded = open
        }
        // NSOutlineView can immediately reuse children of collapsed nodes.
        if open && snapshot?.children[url] == nil { reload(.expand) }
    }
    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = BrowserRow()
        row.depth = max(0, view.level(forItem: item))
        return row
    }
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
        let cell = BrowserCell(frame: R(x: 0, y: 0, width: 200, height: 27))
        let image = NSImageView(
            image: Self.icon(
                node.folder ? (view.isItemExpanded(item) ? "folder-open" : "folder") : symbol(url)))
        image.frame = R(x: 1, y: 6, width: 14, height: 14)
        image.contentTintColor = node.folder ? inkColor : brightInk.withAlphaComponent(0.86)
        let label = NSTextField(labelWithString: node.compactName ?? url.lastPathComponent)
        label.font = displayFont(13, bold: node.folder)
        label.textColor = node.folder ? brightInk : inkColor.withAlphaComponent(node.deleted ? 0.45 : 0.94)
        label.lineBreakMode = .byTruncatingMiddle
        if !node.folder, !url.pathExtension.isEmpty {
            let name = NSMutableAttributedString(attributedString: label.attributedStringValue)
            let length = url.pathExtension.utf16.count + 1
            if name.length > length {
                name.addAttribute(.foregroundColor, value: inkColor.withAlphaComponent(node.deleted ? 0.34 : 0.64),
                                  range: NSRange(location: name.length - length, length: length))
                label.attributedStringValue = name
            }
        }
        if node.ignored {
            label.alphaValue = 0.51
            image.alphaValue = 0.51
        }
        cell.addSubview(image)
        cell.addSubview(label)
        cell.imageView = image
        cell.textField = label
        cell.toolTip = snapshot?.errors[url] ?? url.path
        cell.configure(node.change, expanded: view.isItemExpanded(item))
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
    fileprivate func parentFolder() {
        if let root, root.path != "/" { navigate(root.deletingLastPathComponent()) }
    }
    private func navigate(_ url: URL) {
        guard let shell = console?.shell, shell.atPrompt, !shell.remote,
            url.path.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            NSSound.beep()
            return
        }
        console?.closePreview(focus: false)
        shell.focus()
        shell.terminal.send(txt: "_PROMPT_CD_" + Data(url.path.utf8).base64EncodedString() + "\u{1b}[99~")
    }
    @objc private func clickFile() {
        guard tree.clickedRow >= 0 else { return }
        if let selected, !selected.folder { openItem() }
    }
    @objc private func doubleClick() { if tree.clickedRow >= 0 { openItem() } }
    @objc fileprivate func openItem() {
        guard let selected else { return }
        if selected.folder {
            if let url = liveURL { navigate(url) }
        } else if let preview = console?.previewView, preview.file == selected.url, !(preview is DiffViewer) {
            window?.makeFirstResponder(preview.focusTarget)
        } else {
            console?.showFile(selected, repository: snapshot?.repository)
            if settled == nil { initialPreview = console?.previewView }
        }
    }
    @objc private func openExternally() {
        guard let url = liveURL else { return }
        if FileManager.default.isExecutableFile(atPath: url.path) {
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
    @objc func preview() {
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
            if folder { add("Change Directory", #selector(openItem), "terminal") }
            else { add("Open Externally", #selector(openExternally), "arrow.up.forward.app") }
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
        guard let selected, !selected.folder, !selected.status.isEmpty, let repo = snapshot?.repository else { return }
        console?.showFile(selected, repository: repo, forceDiff: true)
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
