import AppKit

extension Console {
    @objc func searchProject() {
        guard !shell.remote else { NSSound.beep(); return }
        shell.updateDirectory()
        let root = URL(fileURLWithPath: shell.directory, isDirectory: true)
        let hidden = browser?.showsHidden ?? false
        if let current = picker as? ProjectSearch, current.root == root, current.includeHidden == hidden {
            current.focusSearchField()
            return
        }
        ProjectSearch(root: root, includeHidden: hidden).show(in: self)
    }
}

final class ProjectSearch: Picker {
    let root: URL
    let includeHidden: Bool
    private var task: BlockOperation?

    init(root: URL, includeHidden: Bool) {
        self.root = root
        self.includeHidden = includeHidden
        super.init("Project", symbol: "doc.on.doc", columns: .details)
        field.setAccessibilityLabel("Find in project")
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { task?.cancel() }

    override func filter() {
        task?.cancel()
        let query = field.stringValue
        guard !query.isEmpty else {
            task = nil
            display([], status: "")
            return
        }
        beginSearch()
        let work = BlockOperation()
        task = work
        work.addExecutionBlock { [weak self, weak work, root, includeHidden] in
            guard let work else { return }
            // Never fall back to a raw scan of ignored files if Git fails.
            guard let matches = try? ProjectMatch.search(query, root: root, includeHidden: includeHidden, task: work)
            else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.task === work, !work.isCancelled else { return }
                    self.display([], status: "Git error")
                }
                return
            }
            guard !work.isCancelled else { return }
            let ordered = matches.sorted {
                if $0.file == $1.file { return $0.range.location < $1.range.location }
                return $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.task === work, !work.isCancelled, let console = self.console else { return }
                let rows = ordered.map { hit in
                    let path = hit.file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                    return Choice("\(path):\(hit.line)", detail: hit.snippet, emphasis: hit.emphasis) {
                        [weak console] in
                        let entry = BrowserEntry(url: hit.file, folder: false, change: Change())
                        console?.showFile(entry, repository: nil, match: hit)
                    }
                }
                self.display(rows, capped: rows.count == ProjectMatch.limit)
            }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.18) { work.start() }
    }

    override func choose(_ item: Choice) {
        guard let console else { return }
        item.action()
        // Keep the query and result selection available while inspecting the file.
        console.addSubview(self, positioned: .above, relativeTo: console.previewView)
        position()
        window?.makeFirstResponder(field)
    }

    override func dismiss(restore: Bool = true) {
        task?.cancel()
        if let file = console?.filePreview?.file { console?.browser?.revealFile(file) }
        super.dismiss(restore: restore)
    }
}
