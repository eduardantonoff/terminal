import AppKit
import Quartz

extension Console {
    @objc func toggleBrowser() {
        if browser != nil {
            browser = nil
            for session in tabs {
                session.browser?.removeFromSuperview()
                session.browser = nil
            }
            if let picker {
                window?.makeFirstResponder(picker.field)
            } else if let previewView {
                window?.makeFirstResponder(previewView.focusTarget)
            } else {
                shell.focus()
            }
        } else {
            showTabBrowser()
            if let filePreview { browser?.revealFile(filePreview.file) }
        }
        needsLayout = true
    }

    // Keep the outline, selection and scroll position with their session.
    // Only the active outline participates in window layout.
    func showTabBrowser() {
        let panel = tab.browser ?? FileBrowser(console: self)
        if browser !== panel {
            let previousFrame = browser?.frame
            browser?.updateNotifications(visible: false)
            browser?.isHidden = true
            tab.browser = panel
            browser = panel
            if let previousFrame, panel.frame != previousFrame { panel.frame = previousFrame }
            if panel.superview == nil { addSubview(panel) }
            panel.isHidden = false
            panel.updateNotifications(visible: true)
        }
        panel.sync()
    }

    @objc func toggleHidden() {
        if browser == nil { toggleBrowser() }
        browser?.toggleHidden()
    }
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
    private var guideRows = [Range<Int>]()
    private let scroll = NSScrollView()
    private let grip = BrowserGrip()
    private static let remoteMessage = "Local files unavailable in remote sessions."
    private let message = NSTextField(wrappingLabelWithString: FileBrowser.remoteMessage)
    private var reveal: URL?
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
    private(set) var showsHidden = false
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
        message.font = SidebarStyle.font
        message.textColor = inkColor
        addSubview(grip)
        addSubview(scroll)
        addSubview(message)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        tree.addTableColumn(column)
        tree.outlineTableColumn = column
        tree.browser = self
        tree.headerView = nil
        tree.style = .plain
        tree.backgroundColor = .clear
        tree.rowHeight = SidebarStyle.rowHeight
        tree.indentationPerLevel = BrowserRow.indent
        tree.intercellSpacing = .zero
        tree.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tree.delegate = self
        tree.dataSource = self
        tree.target = self
        tree.action = #selector(handleClick)
        tree.doubleAction = #selector(doubleClick)
        tree.setAccessibilityLabel("Project files")
        tree.setDraggingSourceOperationMask(.copy, forLocal: true)
        tree.setDraggingSourceOperationMask(.copy, forLocal: false)
        scroll.drawsBackground = false
        scroll.documentView = tree
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { loading?.cancel() }
    override func layout() {
        super.layout()
        let w = bounds.width - 14
        grip.frame = R(x: bounds.width - 9, y: 0, width: 9, height: bounds.height)
        scroll.frame = R(x: 0, y: 0, width: max(0, w), height: bounds.height)
        message.frame = R(x: 6, y: 5, width: max(0, w - 12), height: 85)
        tree.sizeLastColumnToFit()
    }

    func sync() {
        guard let console, !console.tabs.isEmpty else { return }
        let shell = console.shell
        let url = shell.remote ? nil : URL(fileURLWithPath: shell.directory, isDirectory: true)
        if root != url {
            reveal = nil
            root = url
            watch = nil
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
            message.stringValue = url == nil ? Self.remoteMessage : ""
            message.isHidden = false
            reload()
        } else if needsRescan || !pendingPaths.isEmpty {
            refreshChanges()
        } else if watch == nil && loading == nil && Date() >= retryAfter {
            // Retry only if a volume could not start a stream.
            reload()
        }
    }
    func toggleHidden() {
        if console?.picker is ProjectSearch { console?.picker?.dismiss() }
        showsHidden.toggle()
        settled = nil
        reload()
    }
    func reconcile() { changed([]) }

    // Keep directory notifications active even while a recursive stream is starting.
    // Only the visible browser needs supplemental per-file descriptors.
    func updateNotifications(visible: Bool) {
        guard let settled else { return }
        watch?.update(settled, visible: visible) { [weak self] in self?.changed($0) }
    }

    private func changed(_ paths: [String]) {
        guard let watch, let snapshot, snapshot.requiresRefresh(paths) else { return }
        if paths.isEmpty || pendingPaths.count + paths.count > 512 { needsRescan = true }
        if !needsRescan { pendingPaths.formUnion(paths) }
        watch.schedule { [weak self] in self?.refreshChanges() }
    }

    private func refreshChanges() {
        guard console?.browser === self, loading == nil else { return }
        if needsRescan { reload() } else if !pendingPaths.isEmpty { reload(.events(pendingPaths)) }
    }

    private func reload(_ request: BrowserTree.Update = .full) {
        guard let root else { return }
        let previous = settled
        let folders = expanded
        let hidden = showsHidden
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
                let listing = BrowserTree(
                    root: root, expanded: folders, hidden: hidden, previous: previous, update: .listing, task: work)
                DispatchQueue.main.async { [weak self, weak work] in
                    guard let self, let work, self.loading === work else { return }
                    self.apply(listing, root: root)
                }
            }
        }
        let mode = update
        work.addExecutionBlock { [weak self, weak work] in
            guard work?.isCancelled == false else { return }
            let data = BrowserTree(
                root: root, expanded: folders, hidden: hidden, previous: previous, update: mode, task: work)
            DispatchQueue.main.async { [weak self, weak work] in
                guard let self, let work, self.loading === work else { return }
                self.loading = nil
                let changed: ([String]) -> Void = { [weak self] paths in
                    guard let self, self.root == root else { return }
                    self.changed(paths)
                }
                if self.watch?.paths != data.watchPaths {
                    let watch = BrowserWatch(paths: data.watchPaths)
                    self.watch = watch
                    watch.start(changed: changed) { [weak self, weak watch] in
                        guard let self, self.watch === watch else { return }
                        self.watch = nil
                        self.retryAfter = Date().addingTimeInterval(5)
                    }
                }
                self.settled = data
                self.updateNotifications(visible: self.console?.browser === self)
                self.apply(data, root: root)
                if let viewer = self.initialPreview, self.console?.previewView === viewer,
                    let entry = self.nodes[viewer.file], entry.status == "M"
                {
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
        let selection = reveal ?? selected?.url ?? (console?.browser === self ? console?.filePreview?.file : nil)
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
        } else {
            scroll.contentView.scroll(to: origin)
        }
        updateGuides()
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
                as? BrowserCell
        {
            cell.setExpanded(open)
        }
        updateGuides()
        // NSOutlineView can immediately reuse children of collapsed nodes.
        if open && snapshot?.children[url] == nil { reload(.expand) }
    }
    func outlineView(_ view: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = BrowserRow()
        row.depth = max(0, view.level(forItem: item))
        return row
    }
    func outlineView(_ view: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let url = item as? URL, let node = nodes[url] else { return nil }
        let cell = BrowserCell(node: node, height: view.rowHeight, expanded: view.isItemExpanded(item))
        cell.toolTip = snapshot?.errors[url] ?? url.path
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
    @objc private func handleClick() { clickItem(at: tree.clickedRow) }
    func clickItem(at row: Int) {
        guard row >= 0, row == tree.selectedRow, let item = tree.item(atRow: row) else { return }
        if !tree.isExpandable(item) {
            openItem()
        } else if tree.isItemExpanded(item) {
            tree.collapseItem(item)
        } else {
            tree.expandItem(item)
        }
    }
    @objc private func doubleClick() { if tree.clickedRow >= 0 { openItem() } }
    @objc fileprivate func openItem() {
        guard let selected else { return }
        if selected.folder {
            if let url = liveURL { navigate(url) }
        } else if let preview = console?.filePreview, preview.file == selected.url, !(preview is DiffViewer) {
            window?.makeFirstResponder(preview.focusTarget)
        } else {
            console?.showFile(selected, repository: snapshot?.repository)
            if settled == nil { initialPreview = console?.filePreview }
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
    // Each guide runs from an ancestor to the next child on the selected path.
    private func updateGuides() {
        var spans = [Range<Int>]()
        var row = tree.selectedRow
        if row >= 0, let item = tree.item(atRow: row), tree.isItemExpanded(item),
            let last = entries(item).last, let child = items[last.url]
        {
            let end = tree.row(forItem: child)
            if end > row { spans.append((row + 1)..<(end + 1)) }
        }
        while row >= 0, let item = tree.item(atRow: row), let parent = tree.parent(forItem: item) {
            let start = tree.row(forItem: parent)
            guard start >= 0 && start < row else { break }
            spans.append((start + 1)..<(row + 1))
            row = start
        }
        guideRows = spans.reversed()
        tree.enumerateAvailableRowViews { view, index in
            (view as? BrowserRow)?.activeGuide = self.guideRows.firstIndex { $0.contains(index) }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? BrowserRow)?.activeGuide = guideRows.firstIndex { $0.contains(row) }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        if !restoring { updateGuides() }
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
            if folder {
                add("Change Directory", #selector(openItem), "terminal")
            } else {
                add("Open Externally", #selector(openExternally), "arrow.up.forward.app")
            }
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
        appClipboard.clearContents()
        appClipboard.setString(url.path, forType: .string)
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
