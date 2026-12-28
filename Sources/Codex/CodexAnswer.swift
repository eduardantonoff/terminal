import SwiftUI

// Keep the Markdown cell coordinates. Foundation omits runs for empty cells.
struct CodexTable: Equatable {
    let columns: [PresentationIntent.TableColumn]
    private(set) var rows = [[AttributedString]]()
    private(set) var lengths: [Int]

    init(columns: [PresentationIntent.TableColumn]) {
        self.columns = columns
        lengths = Array(repeating: 0, count: columns.count)
    }

    mutating func add(_ value: AttributedString, row: Int, column: Int) {
        guard columns.indices.contains(column) else { return }
        while rows.count <= row { rows.append(Array(repeating: AttributedString(), count: columns.count)) }
        rows[row][column].append(value)
        lengths[column] = max(lengths[column], rows[row][column].characters.count)
    }

    func cellID(_ block: String, _ row: Int, _ column: Int) -> String { "\(block):\(row):\(column)" }
}

struct CodexBlock: Identifiable {
    enum Style: Equatable { case paragraph, heading, code(String), table(CodexTable) }
    let id: String
    var style: Style
    var content: AttributedString
    var marker: String?
    var depth = 0

    var searchRows: [TranscriptFind.Row] {
        guard case .table(let table) = style else { return [.init(id, String(content.characters))] }
        return table.rows.enumerated().flatMap { row, cells in
            cells.enumerated().map { column, value in
                TranscriptFind.Row(table.cellID(id, row, column), String(value.characters))
            }
        }
    }

    static func render(_ source: String, prefix: String = "") -> [Self] {
        guard !source.isEmpty else { return [] }
        let document = (try? AttributedString(markdown: source)) ?? AttributedString(source)
        var blocks = [Self]()
        var table: CodexTable?
        var tableID: Int?
        func flush() {
            if let table, let tableID {
                blocks.append(Self(id: prefix + "table\(tableID)", style: .table(table), content: AttributedString()))
            }
            table = nil
            tableID = nil
        }
        for (intent, range) in document.runs[\.presentationIntent] {
            var value = AttributedString(document[range])
            value.presentationIntent = nil
            var style = Style.paragraph
            var ordered = false
            var depth = 0
            var marker: String?
            var row = 0
            var column: Int?
            for part in (intent?.components ?? []).reversed() {
                switch part.kind {
                case .header: style = .heading
                case .orderedList: ordered = true
                case .unorderedList: ordered = false
                case .listItem(let index):
                    depth += 1
                    marker = ordered ? "\(index)." : "•"
                case .blockQuote: value.insert(AttributedString("│ "), at: value.startIndex)
                case .codeBlock(let language): style = .code(language ?? "")
                case .table(let columns):
                    if tableID != part.identity {
                        flush()
                        tableID = part.identity
                        table = CodexTable(columns: columns)
                    }
                case .tableRow(let index): row = index
                case .tableCell(let index): column = index
                default: break
                }
            }
            if case .code(let language) = style {
                let text = String(value.characters).trimmingCharacters(in: .newlines)
                value = CodexSyntax.highlight(text, language: language)
            } else {
                for run in value.runs where run.inlinePresentationIntent?.contains(.code) == true && run.link == nil {
                    let text = String(value[run.range].characters)
                    if text.range(of: #"^(?:[\w./-]+/)?[\w-]+\.\w+(?::\d+)?$"#, options: .regularExpression) != nil {
                        value[run.range].link = URL(string: text)
                    }
                }
            }
            if let column {
                table?.add(value, row: row, column: column)
                continue
            }
            flush()
            blocks.append(
                Self(id: prefix + "answer\(blocks.count)", style: style, content: value, marker: marker, depth: depth))
        }
        flush()
        return blocks
    }
}

struct CodexReference {
    let url: URL
    let line: Int?

    init?(_ path: String, directory: String, parseLine: Bool = false) {
        guard directory.hasPrefix("/"), directory != "/", !path.isEmpty, !path.utf8.contains(0) else { return nil }
        var name = path
        var number: Int?
        if parseLine, let suffix = name.range(of: #"(?:#L|:)\d+(?::\d+)?$"#, options: .regularExpression) {
            number = Int(name[suffix].drop(while: { !$0.isNumber }).prefix(while: \.isNumber))
            name.removeSubrange(suffix)
        }
        let base = URL(fileURLWithPath: directory, isDirectory: true)
        let file = URL(fileURLWithPath: name, isDirectory: false, relativeTo: base).standardizedFileURL
        let root = base.resolvingSymlinksInPath().path
        // Resolve the parent separately for files removed by the patch.
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolved = parent.appendingPathComponent(file.lastPathComponent, isDirectory: false)
            .resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(root + "/"), !resolved.pathComponents.contains(".git") else { return nil }
        url = resolved
        line = number
    }
}

extension CodexSelection {
    func openFile(_ path: String, session: CodexSession, diff: Bool) {
        guard let console, let pane = console.previewView as? CodexPane else { return }
        let directory = session.directory
        Task { [weak pane, weak console] in
            let result = await Task.detached(priority: .userInitiated) { () -> (BrowserEntry, URL?, Int?)? in
                guard let link = CodexReference(path, directory: directory, parseLine: !diff) else { return nil }
                let file = link.url
                let repo = BrowserTree.repository(file.deletingLastPathComponent())
                var change = Change()
                if diff, let repo {
                    change = GitChanges.read(repo, paths: [file.path], task: nil)?[file.path] ?? Change()
                }
                guard
                    change.status == "D"
                        || (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                else { return nil }
                return (BrowserEntry(url: file, folder: false, change: change), repo, link.line)
            }.value
            guard let console, let pane, console.previewView === pane,
                pane.rootView.id == session.id
            else { return }
            guard let (entry, repo, line) = result else { NSSound.beep(); return }
            console.showFile(
                entry, repository: repo, forceDiff: diff && !entry.status.isEmpty, fromTranscript: true, line: line)
        }
    }
}
