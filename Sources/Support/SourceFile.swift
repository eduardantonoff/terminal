import Foundation

/// File previews and project matches must use the same normalized UTF-16 offsets.
enum SourceFile {
    static let limit = 2 * 1024 * 1024

    enum Failure: Error {
        case unreadable, tooLarge, binary
    }

    static func read(_ file: URL) throws -> String {
        // Check the opened descriptor. A file can be replaced between the
        // directory scan and this read, including by a FIFO or a symlink.
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw Failure.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.unreadable }
        guard info.st_size <= limit else { throw Failure.tooLarge }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw Failure.tooLarge }
        guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { throw Failure.binary }
        return normalize(text)
    }

    static func normalize(_ text: String) -> String {
        var source = text
        if source.first == "\u{feff}" { source.removeFirst() }
        if source.utf8.contains(13) {
            source = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        return source
    }
}
