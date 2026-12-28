import SwiftUI
import SwiftTerm

@MainActor protocol TranscriptPane: WorkspacePreview {
    var search: TranscriptFind { get }
}

// The native Find panel searches the displayed text, including formatted Markdown.
@MainActor final class TranscriptFind: NSObject, ObservableObject, TerminalFindBarDelegate {
    struct Row: Equatable {
        let id: String
        let text: String
        init(_ id: String, _ text: String) { self.id = id; self.text = text }
    }
    struct Match: Equatable {
        let id: String
        let range: NSRange
    }
    @Published private(set) var target: Match?
    private(set) var bar: FindBar?
    private var rows = [Row]()
    private var matches = [Match]()
    private var index = 0
    private var task: BlockOperation?

    func update(_ content: [Row]) {
        guard rows != content else { return }
        rows = content
        if let bar { findBarSearchTextChanged(bar) }
    }

    func find(_ sender: NSMenuItem, in host: NSView) {
        if let bar {
            switch sender.tag {
            case Int(NSFindPanelAction.next.rawValue): findBar(bar, findNext: true)
            case Int(NSFindPanelAction.previous.rawValue): findBar(bar, findNext: false)
            default: bar.focusSearchField()
            }
            return
        }
        let panel = FindBar(label: "Find")
        bar = panel
        panel.findBarDelegate = self
        host.addSubview(panel)
        panel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            panel.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -FooterGrid.bottomInset),
        ])
        panel.focusSearchField()
    }

    func findBarClose(_ sender: TerminalFindBar) {
        task?.cancel()
        let host = bar?.superview
        bar?.removeFromSuperview()
        bar = nil
        matches = []
        target = nil
        host?.window?.makeFirstResponder(host)
    }

    func findBarOptionsChanged(_ bar: TerminalFindBar) { findBarSearchTextChanged(bar) }

    func findBarSearchTextChanged(_ sender: TerminalFindBar) {
        task?.cancel()
        matches = []
        let previous = target
        target = nil
        guard let bar, !bar.searchText.isEmpty else { sender.setFindStatus(.none); return }
        let options = bar.options
        var pattern = options.regex ? bar.searchText : NSRegularExpression.escapedPattern(for: bar.searchText)
        if options.wholeWord { pattern = "(?<!\\w)(?:" + pattern + ")(?!\\w)" }
        guard
            let expression = try? NSRegularExpression(
                pattern: pattern, options: options.caseSensitive ? [] : .caseInsensitive)
        else { bar.setFindStatus(.message("Invalid expression")); return }
        let job = BlockOperation()
        task = job
        job.addExecutionBlock { [weak self, weak job, weak bar, rows] in
            var hits = [Match]()
            for row in rows {
                if job?.isCancelled != false || hits.count >= 1000 { break }
                expression.enumerateMatches(
                    in: row.text, options: .reportProgress, range: NSRange(location: 0, length: row.text.utf16.count)
                ) { hit, _, stop in
                    if job?.isCancelled != false || hits.count >= 1000 { stop.pointee = true; return }
                    if let range = hit?.range, range.length > 0 { hits.append(Match(id: row.id, range: range)) }
                }
            }
            let result = hits
            DispatchQueue.main.async { [weak self, weak job, weak bar] in
                guard let self, let job, self.task === job, let bar, self.bar === bar else { return }
                self.matches = result
                self.index = result.firstIndex { $0 == previous } ?? 0
                self.reveal(bar)
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { job.start() }
    }

    func findBar(_ bar: TerminalFindBar, findNext forward: Bool) {
        guard !matches.isEmpty else { return }
        index = (index + (forward ? 1 : -1) + matches.count) % matches.count
        reveal(bar)
    }

    private func reveal(_ bar: TerminalFindBar) {
        guard !matches.isEmpty else { bar.setFindStatus(.notFound); return }
        target = matches[index]
        bar.setFindStatus(.matches(current: index + 1, total: matches.count, capped: matches.count == 1000))
    }

    func text(_ value: AttributedString, id: String, offset: Int = 0) -> Text {
        var result = value
        guard let target, target.id == id else { return Text(value) }
        let length = String(value.characters).utf16.count
        let match = NSIntersectionRange(target.range, NSRange(location: offset, length: length))
        if match.length > 0,
            let range = Range(NSRange(location: match.location - offset, length: match.length), in: result)
        {
            result[range].backgroundColor = Color(nsColor: inkColor)
            result[range].foregroundColor = Color(nsColor: screenColor)
        }
        return Text(result)
    }
}
