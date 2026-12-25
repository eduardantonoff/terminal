import Foundation

// Synchronous, for background workers only. The child receives arguments directly,
// never a command assembled from file names or terminal output.
enum ToolRunner {
    enum Failure: Error {
        case cancelled, timedOut, outputLimit, readFailed
    }

    struct Output {
        let status: Int32
        let data: Data
    }

    static func run(
        _ executable: String, _ arguments: [String], timeout: TimeInterval,
        limit: Int, input: Data? = nil, task: Operation? = nil
    ) throws -> Output {
        guard task?.isCancelled != true else { throw Failure.cancelled }
        let process = Process()
        let stdout = Pipe()
        let stdin = input.map { _ in Pipe() }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let stdin { process.standardInput = stdin } else { process.standardInput = FileHandle.nullDevice }
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        let reader = stdout.fileHandleForReading
        defer { try? reader.close() }
        if let input, let writer = stdin?.fileHandleForWriting {
            // Git check-ignore can write results before reading all its input.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                defer { try? writer.close() }
                try? writer.write(contentsOf: input)
            }
        }

        do {
            let deadline = DispatchTime.now() + timeout
            var data = Data()
            var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            // A descendant can keep stdout open beyond the tool's own lifetime.
            // Wait for readability only until the deadline, including after EOF.
            while true {
                guard task?.isCancelled != true else { throw Failure.cancelled }
                let now = DispatchTime.now()
                guard now < deadline else { throw Failure.timedOut }
                let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
                let interval = Int32(clamping: task == nil ? remaining : min(remaining, 100))
                let ready = poll(&descriptor, 1, max(1, interval))
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw Failure.readFailed
                }
                if ready == 0 { continue }
                guard let chunk = try reader.read(upToCount: 32_768), !chunk.isEmpty else { break }
                guard chunk.count <= limit - data.count else { throw Failure.outputLimit }
                data.append(chunk)
            }
            guard finished.wait(timeout: deadline) == .success else { throw Failure.timedOut }
            guard task?.isCancelled != true else { throw Failure.cancelled }
            return Output(status: process.terminationStatus, data: data)
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
    }
}
