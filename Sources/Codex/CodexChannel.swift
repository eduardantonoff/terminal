import Foundation

// One local stream per event, framed by EOF. No history file, polling, or background daemon.
enum CodexChannel {
    static let directory = NSHomeDirectory() + "/Library/Caches/local.lumen.console.activity"
    private static let limit = 1024 * 1024

    static func forward(_ data: Data, in folder: String = directory, time: Date = Date()) {
        guard let fd = LocalSocket.open(at: folder + "/events-v2", server: false) else { return }
        defer { close(fd) }
        guard let event = CodexEvent(data, time: time),
            let packet = try? JSONEncoder().encode(event), packet.count <= limit
        else { return }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: packet)
    }

    private static func readEvent(_ fd: Int32) -> CodexEvent? {
        defer { close(fd) }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        var data = Data()
        do {
            while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
                data.append(bytes)
                guard data.count <= limit else { return nil }
            }
        } catch { return nil }
        return try? JSONDecoder().decode(CodexEvent.self, from: data)
    }

    static func runHook() {
        let time = Date()
        let input = FileHandle.standardInput
        let maxBytes = 4 * 1024 * 1024
        var data = Data()
        while let chunk = try? input.read(upToCount: 65536), !chunk.isEmpty {
            // Drain oversized inputs so the hook runner never gets a broken pipe.
            if data.count <= maxBytes { data.append(chunk) }
        }
        if data.count <= maxBytes { forward(data, time: time) }
        print("{}")
    }

    static func listen(in folder: String = directory, receive: @escaping (CodexEvent) -> Void) -> DispatchSourceRead? {
        var info = stat()
        guard mkdir(folder, 0o700) == 0 || errno == EEXIST,
            lstat(folder, &info) == 0, info.st_uid == getuid(),
            info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0
        else { return nil }
        let path = folder + "/events-v2"
        // A live instance owns its endpoint. Only reclaim a stale socket.
        if let probe = LocalSocket.open(at: path, server: false) {
            close(probe)
            return nil
        }
        if lstat(path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFSOCK, unlink(path) == 0 else { return nil }
        }
        guard let fd = LocalSocket.open(at: path, server: true) else { return nil }
        guard Darwin.listen(fd, 32) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            close(fd); unlink(path); return nil
        }
        let queue = DispatchQueue(label: "local.lumen.codex")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            for _ in 0..<32 {
                let peer = accept(fd, nil, nil)
                guard peer >= 0 else { break }
                _ = fcntl(peer, F_SETFD, FD_CLOEXEC)
                _ = fcntl(peer, F_SETFL, 0)
                if let event = readEvent(peer) {
                    DispatchQueue.main.async { receive(event) }
                }
            }
        }
        source.setCancelHandler {
            unlink(path); close(fd)
        }
        source.resume()
        return source
    }
}
