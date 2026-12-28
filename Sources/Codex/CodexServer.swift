import Foundation

// One serialized stdio connection. Only list operations are exposed. In particular
// a reader must never resume a Desktop thread or take ownership of approvals.
final class CodexServer: @unchecked Sendable {
    static let shared = CodexServer()
    private let queue = DispatchQueue(label: "local.lumen.codex.history", qos: .utility)
    private var child: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var sequence = 0
    private var idle: DispatchWorkItem?
    private enum Failure: Error { case unavailable, disconnected, rejected, timeout, oversized }
    private struct Reply<T: Decodable>: Decodable {
        let id: Int?
        let result: T?
    }
    private struct Ready: Decodable {}

    func recent() async throws -> [CodexThread] {
        let page: CodexPage<CodexThread> = try await query(
            "thread/list",
            [
                "sortKey": "updated_at", "limit": 24, "currentAccountOnly": true,
            ])
        return CodexThread.recent(page.data)
    }

    func turns(_ id: String, cursor: String?) async throws -> CodexPage<CodexSavedTurn> {
        var params: [String: any Sendable] = [
            "threadId": id, "limit": 12, "itemsView": "summary", "sortDirection": "desc",
        ]
        if let cursor { params["cursor"] = cursor }
        return try await query("thread/turns/list", params)
    }

    func activity(_ id: String, turn: String) async throws -> CodexSnapshot {
        let page: CodexPage<CodexItemEntry> = try await query(
            "thread/items/list",
            [
                "threadId": id, "turnId": turn, "limit": 100, "sortDirection": "desc",
                "deferOutput": [String: String](),
            ])
        return CodexSnapshot(turn: turn, entries: page.data)
    }

    func stop() { queue.async { self.close() } }

    private func query<T: Decodable>(_ method: String, _ params: [String: any Sendable]) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.idle?.cancel()
                do {
                    if self.child?.isRunning != true { try self.connect() }
                    let result: T = try self.request(method, params)
                    let idle = DispatchWorkItem { [weak self] in self?.close() }
                    self.idle = idle
                    self.queue.asyncAfter(deadline: .now() + 45, execute: idle)
                    continuation.resume(returning: result)
                } catch {
                    self.close()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func close() {
        idle?.cancel()
        try? input?.close()
        try? output?.close()
        if let child, child.isRunning { child.terminate() }
        child = nil
        input = nil
        output = nil
        buffer = Data()
    }

    private func connect() throws {
        close()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
        ]
        guard let path = paths.first(where: FileManager.default.isExecutableFile) else { throw Failure.unavailable }
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = home
        process.arguments = ["app-server", "--stdio"]
        process.environment = [
            "HOME": home.path, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName(),
        ]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        child = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let _: Ready = try request(
            "initialize",
            [
                "clientInfo": ["name": "lumen", "version": "1.0"], "capabilities": ["experimentalApi": true],
            ])
        try send(["method": "initialized"])
    }

    private func send(_ object: [String: Any]) throws {
        guard let input else { throw Failure.disconnected }
        var packet = try JSONSerialization.data(withJSONObject: object)
        packet.append(10)
        try input.write(contentsOf: packet)
    }

    private func request<T: Decodable>(_ method: String, _ params: [String: Any]) throws -> T {
        guard let output else { throw Failure.disconnected }
        sequence += 1
        try send(["id": sequence, "method": method, "params": params])
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var descriptor = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var chunk = [UInt8](repeating: 0, count: 65536)
        var offset = buffer.startIndex
        while true {
            if let end = buffer[offset...].firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                offset = buffer.startIndex
                let reply = try JSONDecoder().decode(Reply<T>.self, from: line)
                guard reply.id == sequence else { continue }
                guard let result = reply.result else { throw Failure.rejected }
                return result
            }
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { throw Failure.timeout }
            let ready = poll(&descriptor, 1, Int32(left * 1000))
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw Failure.timeout }
            // FileHandle.read(upToCount:) can wait for a full buffer on a pipe.
            // A single read returns the available bytes of the current JSON line.
            let count = Darwin.read(descriptor.fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Failure.disconnected }
            guard buffer.count + count <= 16 * 1024 * 1024 else { throw Failure.oversized }
            offset = buffer.endIndex
            buffer.append(contentsOf: chunk.prefix(count))
        }
    }
}
