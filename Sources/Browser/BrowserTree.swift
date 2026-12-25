import Foundation

struct Change: Equatable {
    var status = ""
    var added = 0
    var removed = 0
}

struct BrowserEntry: Equatable {
    let url: URL
    let folder: Bool
    let change: Change
    var ignored = false
    var compactName: String?
    var status: String { change.status }
    var deleted: Bool { status == "D" }
}

struct BrowserTree: Equatable {
    static let generated: Set<String> = [
        ".git", ".build", ".venv", "node_modules", "__pycache__", "DerivedData", ".next", "dist", "target",
    ]
    var children: [URL: [BrowserEntry]] = [:]
    var repository: URL?
    private(set) var watchPaths = [String]()
    private(set) var directories = Set<String>()
    private var changes = [String: Change]()
    private var statusIncomplete = false
    private var metadata = [String]()

    private var excluded = Set<String>()

    enum Update: Equatable {
        case listing  // First paint, no Git or child probes.
        case expand  // Decorate new directories using existing status.
        case events(Set<String>)  // Coalesced physical paths.
        case full
    }

    // URL.resolvingSymlinksInPath can shorten /private/var back to /var.
    // FSEvents matches and reports physical paths.
    static func physicalPath(_ url: URL) -> String {
        guard let path = realpath(url.path, nil) else { return url.path }
        defer { free(path) }
        return String(cString: path)
    }

    func requiresRefresh(_ paths: [String]) -> Bool {
        // A repo needs nested changes for collapsed folder totals. Outside Git, ignore
        // unrelated activity such as caches deep under the user's home directory.
        if paths.isEmpty { return true }
        if repository != nil {
            return paths.contains { path in
                if metadata.contains(where: { path.hasPrefix($0 + "/objects/") || path.hasPrefix($0 + "/logs/") }) {
                    return false
                }
                if metadata.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
                var parent = (path as NSString).deletingLastPathComponent
                while parent.count > 1 {
                    if directories.contains(parent) { return true }
                    if excluded.contains(parent) { return false }
                    parent = (parent as NSString).deletingLastPathComponent
                }
                return true
            }
        }
        return paths.contains {
            directories.contains($0) || directories.contains(($0 as NSString).deletingLastPathComponent)
        }
    }
    var errors: [URL: String] = [:]

    init(
        root: URL, expanded: Set<URL>, hidden: Bool, previous: BrowserTree? = nil,
        update: Update = .full, task: Operation? = nil
    ) {
        let active = expanded.union([root])
        let base = Self.physicalPath(root)
        let listing = update == .listing
        var targets = active
        switch update {
        case .listing, .expand:
            if let previous { self = previous }
            targets.subtract(children.keys)
            // Retain recently collapsed folders, bounded independently of visible rows.
            let inactive = Set(children.keys).subtracting(active)
            if inactive.count > 32 || inactive.reduce(0, { $0 + (children[$1]?.count ?? 0) }) > 4096 {
                for folder in inactive { children[folder] = nil; errors[folder] = nil }
            }
        case .full, .events:
            repository = Self.repository(root)
            metadata = repository.map(GitChanges.metadataDirectories) ?? []
            guard task?.isCancelled != true else { return }
            var scoped = Set<String>()
            if case let .events(paths) = update, let old = previous, old.repository == repository,
                !old.statusIncomplete, old.metadata == metadata, paths.count <= 64, !paths.isEmpty,
                paths.allSatisfy({ path in
                    path.hasPrefix(base + "/") && !path.hasSuffix("/.gitignore") && !path.hasSuffix("/.gitattributes")
                        && !path.contains("/.git/") && !path.hasSuffix("/.git")
                        && !metadata.contains(where: { path == $0 || path.hasPrefix($0 + "/") })
                })
            {
                // Events use physical paths. The outline uses the user's original root.
                scoped = Set(
                    paths.map {
                        root.appendingPathComponent(String($0.dropFirst(base.count + 1)), isDirectory: false).path
                    })
            }
            if let repository {
                let prior = previous?.repository == repository ? previous?.changes ?? [:] : [:]
                if let delta = GitChanges.read(
                    repository, paths: scoped.isEmpty ? [root.path] : Array(scoped), task: task)
                {
                    changes = delta
                    if !scoped.isEmpty {
                        for (path, mark) in prior
                        where !scoped.contains(path) && !scoped.contains(where: { path.hasPrefix($0 + "/") }) {
                            changes[path] = mark
                        }
                    }
                } else {
                    changes = prior
                    statusIncomplete = true
                    scoped.removeAll()
                }
            }
            guard task?.isCancelled != true else { return }
            if case let .events(paths) = update, let old = previous, !scoped.isEmpty {
                var changed = Set<String>()
                for (path, value) in changes where old.changes[path] != value { changed.insert(path) }
                for path in old.changes.keys where changes[path] == nil { changed.insert(path) }
                for folder in active {
                    let dir = Self.physicalPath(folder)
                    guard let existing = old.children[folder], old.errors[folder] == nil,
                        !paths.contains(where: { $0 == dir || ($0 as NSString).deletingLastPathComponent == dir }),
                        !changed.contains(where: { $0.hasPrefix(folder.path + "/") }),
                        !existing.contains(where: { entry in
                            entry.compactName != nil
                                && paths.contains {
                                    entry.url.path.hasPrefix(($0 as NSString).deletingLastPathComponent + "/")
                                }
                        })
                    else { continue }
                    targets.remove(folder)
                    children[folder] = existing
                    for entry in existing where entry.ignored && old.excluded.contains(entry.url.path) {
                        excluded.insert(entry.url.path)
                    }
                }
            }
        }
        watchPaths = [base] + metadata.filter { !$0.hasPrefix(base + "/") }
        directories = Set(active.map(Self.physicalPath)).union(metadata)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        var listings = [URL: [URL]]()
        for directory in targets {
            guard task?.isCancelled != true else { return }
            do {
                listings[directory] = try FileManager.default.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: keys, options: hidden ? [] : [.skipsHiddenFiles])
            } catch CocoaError.fileReadNoSuchFile where directory != root {
                listings[directory] = []
            } catch { errors[directory] = error.localizedDescription }
        }
        // One check-ignore batch for all visible paths, relative to the browser root.
        let prefixLength = root.path == "/" ? 1 : root.path.count + 1
        func relative(_ dir: URL, _ url: URL) -> String {
            dir == root ? url.lastPathComponent : String(dir.path.dropFirst(prefixLength)) + "/" + url.lastPathComponent
        }
        let ignored =
            repository == nil || listing
            ? Set<String>()
            : GitChanges.ignored(
                root,
                paths: listings.flatMap { dir, urls in urls.map { relative(dir, $0) } }, task: task)
        var probes = listing ? 0 : 96
        for directory in targets.sorted(by: { $0.path < $1.path }) {
            guard task?.isCancelled != true else { return }
            guard let urls = listings[directory] else { continue }
            let prefix = directory.path == "/" ? "/" : directory.path + "/"
            var marks = [String: Change]()
            var folders = Set<String>()
            for (path, change) in changes where path.hasPrefix(prefix) {
                let rest = path.dropFirst(prefix.count)
                guard let name = rest.split(separator: "/").first else { continue }
                let key = String(name)
                if rest.contains("/") {
                    folders.insert(key)
                    marks[key, default: Change()].status = "M"
                    marks[key]?.added += change.added
                    marks[key]?.removed += change.removed
                } else {
                    marks[key] = change
                }
            }
            var entries = urls.map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let folder =
                    values?.isDirectory == true && values?.isPackage != true
                    && values?.isSymbolicLink != true
                var mark = marks.removeValue(forKey: url.lastPathComponent) ?? Change()
                if mark.status == "D" { mark.status = "M" }
                let isIgnored = ignored.contains(relative(directory, url))
                if folder && isIgnored && mark.status.isEmpty { excluded.insert(url.path) }
                let muted = isIgnored || (folder && Self.generated.contains(url.lastPathComponent))
                var target = url
                var components = [url.lastPathComponent]
                // Only fold real project directories. Leave changed paths intact so deleted siblings stay visible.
                if probes > 0, repository != nil, folder, !muted, mark.status.isEmpty, !expanded.contains(url) {
                    for _ in 0..<5 where probes > 0 {
                        probes -= 1
                        guard
                            let contents = try? FileManager.default.contentsOfDirectory(
                                at: target,
                                includingPropertiesForKeys: keys, options: hidden ? [] : [.skipsHiddenFiles]),
                            contents.count == 1, let only = contents.first,
                            !Self.generated.contains(only.lastPathComponent),
                            let child = try? only.resourceValues(forKeys: Set(keys)),
                            child.isDirectory == true, child.isPackage != true, child.isSymbolicLink != true
                        else { break }
                        components.append(only.lastPathComponent)
                        target = only
                    }
                }
                let name = target == url ? nil : components.joined(separator: "/")
                return BrowserEntry(url: target, folder: folder, change: mark, ignored: muted, compactName: name)
            }
            for (name, mark) in marks where hidden || !name.hasPrefix(".") {
                let folder = folders.contains(name)
                guard folder || mark.status == "D" else { continue }
                let url = directory.appendingPathComponent(name, isDirectory: folder)
                guard !FileManager.default.fileExists(atPath: url.path) else { continue }
                entries.append(
                    BrowserEntry(
                        url: url, folder: folder,
                        change: Change(status: "D", added: mark.added, removed: mark.removed)))
            }
            children[directory] = entries.sorted {
                if $0.folder != $1.folder { return $0.folder }
                return ($0.compactName ?? $0.url.lastPathComponent).localizedStandardCompare(
                    $1.compactName ?? $1.url.lastPathComponent)
                    == .orderedAscending
            }
        }
    }

    static func repository(_ root: URL) -> URL? {
        var repo = root
        while !FileManager.default.fileExists(
            atPath: repo.appendingPathComponent(".git", isDirectory: false).path)
        {
            guard repo.path != "/" else { return nil }
            repo.deleteLastPathComponent()
        }
        return repo
    }
}
