import Foundation

enum LocalSocket {
    static func open(at path: String, server: Bool, type: Int32 = SOCK_STREAM) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let size = MemoryLayout<sockaddr_un>.size
        address.sun_len = UInt8(size)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = Darwin.socket(AF_UNIX, type, 0)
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
}
