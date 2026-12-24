import AppKit

// One private endpoint per running app. Only questions and rendered output
// cross this socket. The app owns the credential and launches the bundled agent.
final class SaturnSession {
    static let shared = SaturnSession()
    private let directory = SessionControl()
    private var listener: DispatchSourceRead?
    private let token = UUID().uuidString
    private let store: SaturnKeychain
    private let credentials = DispatchQueue(label: "phoshor.saturn.credentials")
    private var cached: Data?

    init(store: SaturnKeychain = .shared) { self.store = store }

    func key() throws -> Data? {
        try credentials.sync {
            if let cached { return cached }
            cached = try store.read()
            return cached
        }
    }

    func replace(with key: Data?) throws {
        try credentials.sync {
            if let key { try store.save(key) } else { try store.remove() }
            cached = key
        }
    }

    private static func socket(at path: String, server: Bool) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let size = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(size)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                server ? bind(fd, $0, socklen_t(size)) : connect(fd, $0, socklen_t(size))
            }
        }
        guard result == 0 else { close(fd); return nil }
        return fd
    }

    // Called on the main thread when a shell starts.
    func environment() -> String? {
        guard let path = directory?.path else { return nil }
        if listener == nil {
            guard let fd = Self.socket(at: path, server: true) else { return nil }
            guard listen(fd, 8) == 0 else { close(fd); return nil }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global())
            source.setEventHandler { [weak self] in
                let client = accept(fd, nil, nil)
                guard client >= 0 else { return }
                _ = fcntl(client, F_SETFL, 0)
                _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                _ = fcntl(client, F_SETNOSIGPIPE, 1)
                let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
                DispatchQueue.global().async { self?.serve(handle) }
            }
            source.setCancelHandler { close(fd) }
            listener = source
            source.resume()
        }
        return "PHOSHOR_SATURN=" + path + ":" + token
    }

    func stop() {
        listener?.cancel()
        if let path = directory?.path { unlink(path); rmdir((path as NSString).deletingLastPathComponent) }
    }

    private struct Request: Codable {
        let token: String
        let question: Data
        let model: String?
        let columns: Int
    }

    private func serve(_ channel: FileHandle) {
        defer { try? channel.close() }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(channel.fileDescriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while data.last != 10 {
            let count = recv(channel.fileDescriptor, &buffer, buffer.count, 0)
            guard count > 0, data.count + count <= 1024 * 1024 else { return }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard let request = try? JSONDecoder().decode(Request.self, from: data),
              request.token == token else { return }
        let status = SaturnLauncher.run(session: self, question: request.question, model: request.model,
                                        columns: request.columns, channel: channel)
        try? channel.write(contentsOf: Data([UInt8(clamping: status)]))
    }

    static func send() -> Int32 {
        guard let endpoint = ProcessInfo.processInfo.environment["PHOSHOR_SATURN"] else { return unavailable() }
        let fields = endpoint.split(separator: ":")
        guard fields.count == 2, let fd = socket(at: String(fields[0]), server: false) else { return unavailable() }
        let channel = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? channel.close() }
        var size = winsize()
        _ = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size)
        let request = Request(token: String(fields[1]), question: FileHandle.standardInput.readDataToEndOfFile(),
                              model: ProcessInfo.processInfo.environment["SATURN_MODEL"], columns: Int(size.ws_col))
        do {
            try channel.write(contentsOf: JSONEncoder().encode(request) + Data([10]))
            // Keep the last byte for the exit code. Forward all other bytes as they arrive.
            var pending = Data()
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let count = recv(fd, &buffer, buffer.count, 0)
                if count == 0 { break }
                guard count > 0 else { return unavailable() }
                pending.append(contentsOf: buffer.prefix(count))
                try FileHandle.standardOutput.write(contentsOf: pending.dropLast())
                pending = Data(pending.suffix(1))
            }
            if let status = pending.last, status < 10 { return Int32(status) }
        } catch {}
        return unavailable()
    }

    private static func unavailable() -> Int32 {
        FileHandle.standardError.write(Data("Saturn · Open a new tab in the updated phoshor app.\n".utf8))
        return 1
    }
}
