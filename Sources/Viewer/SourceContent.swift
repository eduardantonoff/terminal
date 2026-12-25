import Foundation

struct SourceContent {
    let string: String
    private(set) var spans = [CodeSyntax.Span]()
    let lines: [Int: Int]
    private(set) var index = SourceIndex()

    private final class Cached {
        let value: SourceContent
        init(_ value: SourceContent) { self.value = value }
    }
    private static let cache: NSCache<NSURL, Cached> = {
        let store = NSCache<NSURL, Cached>()
        store.countLimit = 24
        store.totalCostLimit = 24 * 1024 * 1024
        return store
    }()

    init(entry: BrowserEntry, repository: URL?, beforeHighlight: ((SourceContent) -> Bool)? = nil) {
        let source: String
        do {
            if entry.deleted {
                guard let old = repository.flatMap({ GitChanges.blob($0, file: entry.url) }) else {
                    throw SourceFile.Failure.unreadable
                }
                guard !old.utf8.contains(0) else { throw SourceFile.Failure.binary }
                source = SourceFile.normalize(old)
            } else {
                source = try SourceFile.read(entry.url)
            }
        } catch {
            switch error {
            case SourceFile.Failure.tooLarge: string = "File exceeds 2 MiB · Space for Quick Look"
            case SourceFile.Failure.binary:
                string = entry.deleted ? "Binary file" : "Binary or unsupported encoding · Space for Quick Look"
            default:
                string =
                    entry.deleted ? "Unable to read previous version from HEAD (2 MiB limit)" : "Unable to read file"
            }
            lines = [:]
            return
        }
        // Compare exact bytes so an atomic save with unchanged size or mtime
        // cannot reuse incorrect UTF-16 ranges from the previous file.
        let key = entry.url as NSURL
        if let hit = Self.cache.object(forKey: key), hit.value.string.utf8.elementsEqual(source.utf8) {
            self = hit.value
            return
        }
        string = source
        var numbers = [0: 1]
        for (i, unit) in source.utf16.enumerated() where unit == 10 {
            numbers[i + 1] = numbers.count + 1
        }
        lines = numbers
        guard beforeHighlight?(self) != false else { return }
        spans = CodeSyntax.spans(source, file: entry.url)
        index = SourceIndex(source, spans: spans, language: CodeSyntax.language(entry.url))
        let cost = source.utf16.count * 2 + spans.count * 32 + numbers.count * 128 + index.pairs.count * 48
        if cost <= Self.cache.totalCostLimit { Self.cache.setObject(Cached(self), forKey: key, cost: cost) }
    }
}
