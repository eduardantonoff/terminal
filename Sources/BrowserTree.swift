import Foundation

struct BrowserEntry: Equatable {
    let url: URL
    let folder: Bool
    let status: String
    var deleted: Bool { status == "D" }
}

struct BrowserTree: Equatable {
    var children: [URL: [BrowserEntry]] = [:]
    var errors: [URL: String] = [:]

    init(root: URL, expanded: Set<URL>, hidden: Bool) {
        let changes = Self.gitChanges(root)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        for directory in expanded.union([root]) {
            do {
                let urls = try FileManager.default.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: keys, options: hidden ? [] : [.skipsHiddenFiles])
                let prefix = directory.path == "/" ? "/" : directory.path + "/"
                var marks = [String: String]()
                for (path, status) in changes where path.hasPrefix(prefix) {
                    let rest = path.dropFirst(prefix.count)
                    guard let name = rest.split(separator: "/").first else { continue }
                    marks[String(name)] = rest.contains("/") ? "M" : status
                }
                var entries = urls.map { url in
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    let folder =
                        values?.isDirectory == true && values?.isPackage != true
                        && values?.isSymbolicLink != true
                    let mark = marks.removeValue(forKey: url.lastPathComponent) ?? ""
                    return BrowserEntry(url: url, folder: folder, status: mark == "D" ? "M" : mark)
                }
                for (name, mark) in marks where mark == "D" && (hidden || !name.hasPrefix(".")) {
                    entries.append(
                        BrowserEntry(
                            url: directory.appendingPathComponent(name, isDirectory: false), folder: false,
                            status: "D"))
                }
                children[directory] = entries.sorted {
                    if $0.folder != $1.folder { return $0.folder }
                    return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent)
                        == .orderedAscending
                }
            } catch { errors[directory] = error.localizedDescription }
        }
    }

    private static func gitChanges(_ root: URL) -> [String: String] {
        var repo = root
        while !FileManager.default.fileExists(
            atPath: repo.appendingPathComponent(".git", isDirectory: false).path)
        {
            guard repo.path != "/" else { return [:] }
            repo.deleteLastPathComponent()
        }
        let git = Process()
        let pipe = Pipe()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = [
            "--no-optional-locks", "-C", repo.path, "-c", "core.fsmonitor=false", "status", "--porcelain=v1",
            "-z", "--no-renames", "--untracked-files=normal", "--", root.path,
        ]
        git.standardOutput = pipe
        git.standardError = FileHandle.nullDevice
        do { try git.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        git.waitUntilExit()
        guard git.terminationStatus == 0 else { return [:] }
        var marks = [String: String]()
        for record in data.split(separator: 0) where record.count > 3 {
            let code = String(decoding: record.prefix(2), as: UTF8.self)
            let name = String(decoding: record.dropFirst(3), as: UTF8.self)
            let status = code.contains("D") ? "D" : (code.contains("A") || code == "??" ? "A" : "M")
            marks[repo.appendingPathComponent(name, isDirectory: false).path] = status
        }
        return marks
    }
}
