import Foundation

enum SaturnLauncher {
    static func run(
        session: SaturnSession, question: Data, model: String?, columns: Int,
        channel: FileHandle
    ) -> Int32 {
        func fail(_ message: String) -> Int32 {
            try? channel.write(contentsOf: Data(("Saturn · " + message + "\n").utf8))
            return 1
        }
        guard let script = Bundle.main.url(forResource: "saturn", withExtension: "py", subdirectory: "zsh"),
            let user = getpwuid(getuid())
        else { return fail("Cannot locate the bundled assistant.") }
        let home = String(cString: user.pointee.pw_dir)
        let runners = ["/opt/homebrew/bin/uv", "/usr/local/bin/uv", home + "/.local/bin/uv"]
        guard let uv = runners.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            return fail("Install uv with brew install uv.")
        }
        let secret: Data
        do {
            guard let key = try session.key() else {
                return fail("Add your API key in phoshor → Settings → Saturn.")
            }
            secret = key
        } catch { return fail("Keychain access failed. Check phoshor → Settings → Saturn.") }

        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: uv)
        task.arguments = ["--no-config", "--quiet", "run", "--locked", "--script", script.path, "--keychain"]
        task.currentDirectoryURL = URL(fileURLWithPath: "/")
        var env = ["HOME": home, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
        env["SATURN_MODEL"] = model
        env["LANG"] = "en_US.UTF-8"
        if columns > 0 {
            env["COLUMNS"] = String(min(columns, 1000))
            env["TERM"] = "xterm-256color"
            env["COLORTERM"] = "truecolor"
        }
        task.environment = env
        task.standardInput = pipe
        task.standardOutput = channel
        task.standardError = channel
        do {
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try task.run()
            // The helper exits on Ctrl-C. Stop the agent when its socket closes.
            let disconnect = DispatchSource.makeReadSource(fileDescriptor: channel.fileDescriptor, queue: .global())
            disconnect.setEventHandler {
                disconnect.cancel()
                if task.isRunning { task.interrupt() }
            }
            disconnect.resume()
            defer { disconnect.cancel() }
            try pipe.fileHandleForWriting.write(contentsOf: secret + Data([10]) + question)
            try pipe.fileHandleForWriting.close()
            task.waitUntilExit()
            return task.terminationStatus == 0 ? 0 : 1
        } catch {
            try? pipe.fileHandleForWriting.close()
            return fail("Unable to start the bundled assistant.")
        }
    }
}
