import AppKit

struct ProjectMatch {
    let file: URL
    let line: Int
    let range: NSRange
    let snippet: String
    let emphasis: NSRange

    static let limit = 500
    static func search(_ query: String, root: URL, includeHidden: Bool, task: Operation) -> [ProjectMatch] {
        guard !query.isEmpty else { return [] }
        var found = [ProjectMatch]()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isDirectoryKey]
        func visit(_ file: URL) {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink != true, (info.fileSize ?? 0) <= GitChanges.sourceLimit,
                  let handle = try? FileHandle(forReadingFrom: file) else { return }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: GitChanges.sourceLimit + 1),
                  data.count <= GitChanges.sourceLimit, !data.contains(0),
                  var source = String(data: data, encoding: .utf8) else { return }
            if source.first == "\u{feff}" { source.removeFirst() }
            let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") as NSString
            var cursor = 0, line = 1, counted = 0
            while cursor < text.length && found.count < limit && !task.isCancelled {
                let hit = text.range(of: query, options: [.caseInsensitive, .literal],
                                     range: NSRange(location: cursor, length: text.length - cursor))
                guard hit.location != NSNotFound, hit.length > 0 else { break }
                for i in counted..<hit.location where text.character(at: i) == 10 { line += 1 }
                counted = hit.location
                let row = text.lineRange(for: hit)
                let start = max(row.location, hit.location - 10)
                let end = min(NSMaxRange(row), NSMaxRange(hit) + 65)
                let slice = text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
                let snippet = text.substring(with: slice).replacingOccurrences(of: "\t", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                found.append(ProjectMatch(file: file, line: line, range: hit, snippet: snippet,
                    emphasis: NSRange(location: hit.location - slice.location, length: hit.length)))
                cursor = NSMaxRange(hit)
            }
        }
        if let files = GitChanges.searchFiles(root) {
            let base = root.resolvingSymlinksInPath().path + "/"
            for path in files {
                if task.isCancelled || found.count >= limit { break }
                if !includeHidden && path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                let file = root.appendingPathComponent(path, isDirectory: false)
                guard file.resolvingSymlinksInPath().path.hasPrefix(base) else { continue }
                autoreleasepool { visit(file) }
            }
        } else if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                    options: includeHidden ? [.skipsPackageDescendants] : [.skipsPackageDescendants, .skipsHiddenFiles]) {
            for case let file as URL in files {
                if task.isCancelled || found.count >= limit { break }
                if BrowserTree.generated.contains(file.lastPathComponent) {
                    files.skipDescendants()
                    continue
                }
                autoreleasepool { visit(file) }
            }
        }
        return found
    }
}

extension Console {
    @objc func searchProject() {
        if browser == nil { toggleBrowser() }
        browser?.startSearch()
    }
}

final class ProjectSearch: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    override var isFlipped: Bool { true }
    private let root: URL
    private let includeHidden: Bool
    private weak var console: Console?
    private let field = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private var task: BlockOperation?
    private var groups = [(file: URL, hits: [ProjectMatch])]()
    private var collapsed = Set<URL>()
    private var rows = [(group: Int, hit: ProjectMatch?)]()

    init(console: Console, root: URL, includeHidden: Bool) {
        self.console = console
        self.root = root
        self.includeHidden = includeHidden
        super.init(frame: .zero)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = displayFont(14)
        field.textColor = brightInk
        field.placeholderAttributedString = NSAttributedString(string: "Search files", attributes: [
            .foregroundColor: inkColor.withAlphaComponent(0.55)])
        field.setAccessibilityLabel("Find in project")
        field.delegate = self
        status.font = displayFont(11)
        status.textColor = inkColor.withAlphaComponent(0.7)
        status.lineBreakMode = .byTruncatingMiddle
        status.stringValue = root.lastPathComponent
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 25
        table.intercellSpacing = .zero
        table.addTableColumn(NSTableColumn(identifier: .init("results")))
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(choose)
        table.setAccessibilityLabel("Project matches")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = table
        [field, status, scroll].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { task?.cancel() }
    func focus() { window?.makeFirstResponder(field); field.selectText(nil) }

    override func layout() {
        super.layout()
        let w = max(0, bounds.width - 16)
        field.frame = R(x: 8, y: 6, width: w, height: 20)
        status.frame = R(x: 7, y: 39, width: w, height: 17)
        scroll.frame = R(x: 0, y: 62, width: bounds.width, height: max(0, bounds.height - 62))
        table.sizeLastColumnToFit()
    }
    override func draw(_ dirtyRect: NSRect) {
        surface(0.085).setFill()
        R(x: 0, y: 0, width: bounds.width, height: 32).fill()
    }
    func controlTextDidChange(_ obj: Notification) {
        task?.cancel()
        collapsed.removeAll()
        groups.removeAll()
        rebuild()
        let query = field.stringValue
        status.stringValue = query.isEmpty ? root.lastPathComponent : "Searching…"
        guard !query.isEmpty else { return }
        let work = BlockOperation()
        task = work
        work.addExecutionBlock { [weak self, weak work, root, includeHidden] in
            guard let work else { return }
            let matches = ProjectMatch.search(query, root: root, includeHidden: includeHidden, task: work)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.task === work, !work.isCancelled else { return }
                var counts = [URL: [ProjectMatch]]()
                for hit in matches { counts[hit.file, default: []].append(hit) }
                self.groups = counts.sorted { $0.key.path.localizedStandardCompare($1.key.path) == .orderedAscending }
                    .map { ($0.key, $0.value) }
                let cap = matches.count == ProjectMatch.limit ? "+" : ""
                self.status.stringValue = "\(matches.count)\(cap) matches in \(counts.count) files"
                self.rebuild()
            }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.18) { work.start() }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let step = command == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            var index = table.selectedRow + step
            while rows.indices.contains(index) && rows[index].hit == nil { index += step }
            if rows.indices.contains(index) {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                table.scrollRowToVisible(index)
            }
        case #selector(NSResponder.insertNewline(_:)): choose()
        default: return false
        }
        return true
    }
    private func rebuild() {
        rows.removeAll()
        for (i, group) in groups.enumerated() {
            rows.append((i, nil))
            if !collapsed.contains(group.file) { rows.append(contentsOf: group.hits.map { (i, $0) }) }
        }
        table.deselectAll(nil)
        table.reloadData()
        table.scroll(.zero)
    }
    @objc private func choose() {
        let index = table.selectedRow >= 0 ? table.selectedRow : rows.firstIndex { $0.hit != nil } ?? -1
        guard rows.indices.contains(index) else { return }
        let file = groups[rows[index].group].file
        if let hit = rows[index].hit {
            console?.showFile(BrowserEntry(url: file, folder: false, change: Change()), repository: nil, match: hit)
        } else {
            if !collapsed.insert(file).inserted { collapsed.remove(file) }
            rebuild()
            window?.makeFirstResponder(field)
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { BrowserRow() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let group = groups[rows[row].group]
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        if let hit = rows[row].hit {
            label.lineBreakMode = .byClipping
            label.usesSingleLineMode = true
            let prefix = String(format: "%4d  ", hit.line)
            let available = max(0, Int(tableView.bounds.width / 7.3) - prefix.count - hit.emphasis.length - 3)
            let text = hit.snippet as NSString
            let offset = max(0, hit.emphasis.location - min(available, 7))
            let start = text.rangeOfComposedCharacterSequence(at: offset).location
            let part = text.substring(from: start)
            let value = NSMutableAttributedString(string: prefix + part, attributes: [
                .font: displayFont(12), .foregroundColor: inkColor.withAlphaComponent(0.64)])
            let range = NSRange(location: prefix.utf16.count + hit.emphasis.location - start, length: hit.emphasis.length)
            value.addAttributes([.foregroundColor: brightInk, .backgroundColor: surface(0.15)], range: range)
            label.attributedStringValue = value
        } else {
            label.font = displayFont(12, bold: true)
            label.textColor = brightInk
            let path = group.file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
            label.stringValue = (collapsed.contains(group.file) ? "▸ " : "▾ ") + path + "  \(group.hits.count)"
        }
        label.toolTip = group.file.path
        return label
    }
}
