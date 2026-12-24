import Foundation

enum GitChanges {
    // Run off the main thread. Paths are literal, including names containing tabs and newlines.
    private static func run(_ root: URL, _ args: [String], limit: Int = .max, input: Data? = nil) -> (Int32, String) {
        let git = Process(), pipe = Pipe()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["--no-optional-locks"] + (args.first == "check-ignore" ? [] : ["--literal-pathspecs"]) + ["-C", root.path,
                         "-c", "core.fsmonitor=false"] + args
        let stdin = input.map { _ in Pipe() }
        if let stdin { git.standardInput = stdin }
        else { git.standardInput = FileHandle.nullDevice }
        git.standardOutput = pipe
        git.standardError = FileHandle.nullDevice
        // Drain stdout before waiting. A termination callback avoids the polling
        // delay of Process.waitUntilExit on background threads.
        let finished = DispatchSemaphore(value: 0)
        git.terminationHandler = { _ in finished.signal() }
        do { try git.run() } catch { return (-1, error.localizedDescription) }
        if let input, let writer = stdin?.fileHandleForWriting {
            // Git can emit matches before it has consumed all the paths.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                defer { try? writer.close() }
                try? writer.write(contentsOf: input)
            }
        }
        var data = Data()
        while data.count <= limit {
            let chunk = pipe.fileHandleForReading.readData(ofLength: 32768)
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        pipe.fileHandleForReading.closeFile()
        finished.wait()
        return (data.count > limit ? -2 : git.terminationStatus, String(decoding: data.prefix(limit), as: UTF8.self))
    }

    private static let diff = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames"]
    private static func base(_ repo: URL) -> String {
        let head = run(repo, ["rev-parse", "--verify", "HEAD"])
        if head.0 == 0 { return head.1.trimmingCharacters(in: .newlines) }
        return run(repo, ["hash-object", "-t", "tree", "/dev/null"]).1.trimmingCharacters(in: .newlines)
    }

    // A linked worktree has its own index and HEAD but shares refs with the main checkout.
    static func metadataDirectories(_ repo: URL) -> [String] {
        let git = repo.appendingPathComponent(".git")
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &directory), directory.boolValue {
            return [BrowserTree.physicalPath(git)]
        }
        let result = run(repo, ["rev-parse", "--path-format=absolute", "--git-common-dir", "--git-dir"])
        guard result.0 == 0 else { return [] }
        var paths = [String]()
        for path in result.1.split(separator: "\n").map({ BrowserTree.physicalPath(URL(fileURLWithPath: String($0))) }) {
            if !paths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { paths.append(path) }
        }
        return paths
    }

    static func read(_ repo: URL, under root: URL) -> [String: Change] {
        let status = run(repo, ["status", "--porcelain=v1", "-z", "--no-renames", "-uall", "--", root.path])
        guard status.0 == 0, !status.1.isEmpty else { return [:] }
        var result = [String: Change]()
        for record in status.1.split(separator: "\0") {
            let code = record.prefix(2)
            let path = String(record.dropFirst(3))
            let mark = code == "??" ? "?" : code.contains("D") ? "D" : code.contains("A") ? "A" : "M"
            result[path] = Change(status: mark)
        }
        let tracked = result.values.contains { $0.status != "?" }
        let stats = tracked ? run(repo, diff + ["--numstat", "-z", base(repo), "--", root.path]).1 : ""
        for record in stats.split(separator: "\0") {
            let fields = record.split(separator: "\t", maxSplits: 2)
            guard fields.count == 3 else { continue }
            let path = String(fields[2])
            result[path]?.added = Int(fields[0]) ?? 0
            result[path]?.removed = Int(fields[1]) ?? 0
        }
        var absolute = [String: Change]()
        for (path, change) in result {
            absolute[repo.appendingPathComponent(path, isDirectory: false).path] = change
        }
        return absolute
    }

    static func searchFiles(_ root: URL) -> [String]? {
        guard BrowserTree.repository(root) != nil else { return nil }
        let (status, list) = run(root, ["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "."])
        guard status == 0 else { return nil }
        return list.split(separator: "\0").map(String.init)
    }

    static func ignored(_ root: URL, paths: [String]) -> Set<String> {
        guard !paths.isEmpty else { return [] }
        // check-ignore rejects --literal-pathspecs. Prefix paths to keep leading colons literal.
        var input = Data()
        for path in paths {
            input.append(contentsOf: "./".utf8)
            input.append(contentsOf: path.utf8)
            input.append(0)
        }
        let (_, output) = run(root, ["check-ignore", "--stdin", "-z"], input: input)
        return Set(output.split(separator: "\0").map { String($0.dropFirst(2)) })
    }

    static let sourceLimit = 2 * 1024 * 1024

    static func blob(_ repo: URL, file: URL, revision: String = "HEAD") -> String? {
        // Foundation can enumerate /var as /private/var. Preserve the final component for symlinks.
        let root = repo.resolvingSymlinksInPath().pathComponents
        let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        guard parent.starts(with: root) else { return nil }
        let path = (parent.dropFirst(root.count) + [file.lastPathComponent]).joined(separator: "/")
        let (status, text) = run(repo, ["cat-file", "blob", revision + ":" + path], limit: sourceLimit)
        return status == 0 ? text : nil
    }

    private final class CachedDiff {
        let base: String, patch: String, rows: [DiffRow]
        init(_ base: String, _ patch: String, _ rows: [DiffRow]) {
            self.base = base
            self.patch = patch
            self.rows = rows
        }
    }
    private static let cache: NSCache<NSURL, CachedDiff> = {
        let store = NSCache<NSURL, CachedDiff>()
        store.countLimit = 16
        store.totalCostLimit = 16 * 1024 * 1024
        return store
    }()

    static func diffRows(_ repo: URL, file: BrowserEntry, cancelled: () -> Bool = { false }) -> [DiffRow] {
        let revision = file.status == "?" ? "" : base(repo)
        guard !cancelled() else { return [] }
        let patch = patch(repo, file: file, revision: revision)
        let key = file.url as NSURL
        if let hit = cache.object(forKey: key), hit.base == revision, hit.patch.utf8.elementsEqual(patch.utf8) {
            return hit.rows
        }
        guard !cancelled() else { return [] }
        var rows = DiffRow.parse(patch)
        guard rows.contains(where: { $0.note == nil }) else { return rows }
        defer {
            let cost = patch.utf8.count * 6 + rows.count * 256
            if !cancelled(), cost <= cache.totalCostLimit {
                cache.setObject(CachedDiff(revision, patch, rows), forKey: key, cost: cost)
            }
        }
        guard !cancelled(), CodeSyntax.language(file.url) != nil else { return rows }
        if rows.contains(where: { $0.left != nil }), let old = blob(repo, file: file.url, revision: revision) {
            CodeSyntax.highlight(old, file: file.url, rows: &rows, side: \.left)
        }
        if !cancelled(), rows.contains(where: { $0.right != nil }) {
            if patch.hasPrefix("STAGED\n") {
                if let staged = blob(repo, file: file.url, revision: "") { CodeSyntax.highlight(staged, file: file.url, rows: &rows, side: \.right) }
            } else if (try? file.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let handle = try? FileHandle(forReadingFrom: file.url) {
                defer { try? handle.close() }
                if let data = try? handle.read(upToCount: sourceLimit + 1), data.count <= sourceLimit {
                    CodeSyntax.highlight(String(decoding: data, as: UTF8.self), file: file.url, rows: &rows, side: \.right)
                }
            }
        }
        return rows
    }

    private static func patch(_ repo: URL, file: BrowserEntry, revision: String) -> String {
        let options = diff + ["--diff-algorithm=histogram", "--unified=4"]
        let path = file.url.path
        let newFile = file.status == "?"
        if newFile {
            guard let info = try? file.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true else { return "No text preview available" }
            if (info.fileSize ?? 0) > 512 * 1024 { return "Diff too large to display (512 KiB limit)" }
        }
        let args = newFile ? ["--no-index", "--", "/dev/null", path] : [revision, "--", path]
        let (status, text) = run(repo, options + args, limit: 512 * 1024)
        if status == -2 { return "Diff too large to display (512 KiB limit)" }
        guard status == 0 || (newFile && status == 1) else { return "Unable to load diff" }
        if !text.isEmpty { return text }
        // Staged changes may be exactly reversed by working-tree edits.
        let staged = run(repo, options + ["--cached", "--", path], limit: 512 * 1024)
        return staged.0 == 0 && !staged.1.isEmpty ? "STAGED\n" + staged.1 : "No line changes"
    }
}
