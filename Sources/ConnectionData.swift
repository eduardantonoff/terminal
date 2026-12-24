import Foundation

// Only fixed local tools. Neither terminal titles nor SSH config lines become commands.
enum ConnectionTool {
    static func output(_ path: String, _ args: [String], limit: Int = 8 * 1024 * 1024) -> Data? {
        let task = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { _ in done.signal() }
        do { try task.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [weak task] in
            if let task, task.isRunning { task.terminate() }
        }
        var data = Data()
        while data.count <= limit {
            let part = pipe.fileHandleForReading.readData(ofLength: 16384)
            if part.isEmpty { break }
            data.append(part)
        }
        pipe.fileHandleForReading.closeFile()
        done.wait()
        return data.count <= limit && task.terminationStatus == 0 ? data : nil
    }
}

struct ConnectionDirectory {
    struct Host: Equatable {
        let name: String
        var address: String
    }
    var hosts = [Host]()

    func available(excluding used: Set<String>, showAll: Bool) -> (visible: [Host], total: Int) {
        let free = hosts.filter { !used.contains($0.name) }
        return (showAll ? free : Array(free.prefix(3)), free.count)
    }

    static func valid(_ name: String) -> Bool {
        name.range(of: #"\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,252}\z"#, options: .regularExpression) != nil
    }

    static func load() -> ConnectionDirectory {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        let config = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return ConnectionDirectory(config: config)
    }

    init(config: String) {
        // Discover explicit aliases only. OpenSSH resolves settings and credentials.
        var group = [Int]()
        var seen = Set<String>()
        for line in config.split(whereSeparator: \.isNewline) {
            let words = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }
                .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            switch words.first?.lowercased() {
            case "host":
                group.removeAll()
                for name in words.dropFirst() where Self.valid(name) && seen.insert(name.lowercased()).inserted {
                    group.append(hosts.count)
                    hosts.append(Host(name: name, address: name))
                }
            case "match": group.removeAll()
            case "hostname" where words.count == 2:
                for i in group { hosts[i].address = words[1] }
                group.removeAll()
            default: break
            }
        }
        hosts.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct NetworkReading {
    let address: String
    let rtt: Double?

    static func sample(_ pids: [pid_t]) -> [pid_t: NetworkReading] {
        guard !pids.isEmpty else { return [:] }
        let args = ["-n", "-x", "-m", "tcp", "-L", "1", "-J", "rtt_avg"]
        guard let data = ConnectionTool.output("/usr/bin/nettop", args + pids.flatMap { ["-p", String($0)] }) else { return [:] }
        return parse(String(decoding: data, as: UTF8.self), allowed: Set(pids))
    }

    static func parse(_ text: String, allowed: Set<pid_t>) -> [pid_t: NetworkReading] {
        var result = [pid_t: NetworkReading]()
        var pid: pid_t?
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next()?.split(separator: ",", omittingEmptySubsequences: false),
            let rtt = header.firstIndex(of: "rtt_avg") else { return [:] }
        while let line = lines.next() {
            let cells = line.split(separator: ",", omittingEmptySubsequences: false)
            let name = cells[0]
            guard name.hasPrefix("tcp4 ") || name.hasPrefix("tcp6 ") else {
                pid = name.split(separator: ".").last.flatMap { pid_t($0) }
                continue
            }
            guard let pid, allowed.contains(pid), result[pid] == nil, cells.count > rtt,
                let start = name.range(of: "<->")?.upperBound else { continue }
            let remote = name[start...]
            guard !remote.hasPrefix("*"), let colon = remote.lastIndex(of: ":") else { continue }
            let address = String(remote[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let delay = cells[rtt].split(separator: " ").first.flatMap { Double($0) }
            result[pid] = NetworkReading(address: address, rtt: delay)
        }
        return result
    }
}
