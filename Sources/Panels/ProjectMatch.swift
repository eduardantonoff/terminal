import Foundation

struct ProjectMatch {
    let file: URL
    let line: Int
    let range: NSRange
    let snippet: String
    let emphasis: NSRange

    static let limit = 500
    static func search(_ query: String, root: URL, includeHidden: Bool, task: Operation) throws -> [ProjectMatch] {
        guard !query.isEmpty else { return [] }
        var found = [ProjectMatch]()
        func visit(_ file: URL) {
            guard let source = try? SourceFile.read(file) else { return }
            let text = source as NSString
            var cursor = 0, line = 1, counted = 0
            while cursor < text.length && found.count < limit && !task.isCancelled {
                let hit = text.range(
                    of: query, options: [.caseInsensitive, .literal],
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
                found.append(
                    ProjectMatch(
                        file: file, line: line, range: hit, snippet: snippet,
                        emphasis: NSRange(location: hit.location - slice.location, length: hit.length)))
                cursor = NSMaxRange(hit)
            }
        }
        if let files = try GitChanges.searchFiles(root, task: task) {
            let base = root.resolvingSymlinksInPath().path + "/"
            for path in files {
                if task.isCancelled || found.count >= limit { break }
                if !includeHidden && path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                let file = root.appendingPathComponent(path, isDirectory: false)
                guard file.resolvingSymlinksInPath().path.hasPrefix(base) else { continue }
                autoreleasepool { visit(file) }
            }
        } else if !task.isCancelled,
            let files = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: includeHidden ? [.skipsPackageDescendants] : [.skipsPackageDescendants, .skipsHiddenFiles])
        {
            for case let file as URL in files {
                if task.isCancelled || found.count >= limit { break }
                guard file.hasDirectoryPath else {
                    autoreleasepool { visit(file) }
                    continue
                }
                if BrowserTree.generated.contains(file.lastPathComponent) {
                    files.skipDescendants()
                }
            }
        }
        return found
    }
}
