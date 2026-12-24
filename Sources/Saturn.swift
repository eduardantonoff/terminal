import AppKit
import Security

struct SaturnKeychain {
    let service: String
    static let shared = SaturnKeychain(service: "local.lumen.console.saturn")

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "OPENAI_API_KEY"]
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }

    func exists() throws -> Bool {
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        try check(status)
        return true
    }

    func read() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return result as? Data
    }

    func save(_ key: Data) throws {
        let attributes = [kSecValueData as String: key]
        var item = query
        item[kSecAttrLabel as String] = "phoshor · Saturn API key"
        item[kSecValueData as String] = key
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}

extension Console {
    @objc func saturnSettings() {
        let store = SaturnKeychain.shared
        do {
            let saved = try store.exists()
            let alert = NSAlert()
            alert.window.appearance = displayAppearance
            alert.messageText = "Saturn · OpenAI API key"
            alert.informativeText = saved
                ? "Saved in macOS Keychain. Paste a new key to replace it."
                : "Paste your API key to save it in macOS Keychain."
            let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 345, height: 28))
            input.placeholderString = "OpenAI API key"
            input.setAccessibilityLabel("OpenAI API key")
            input.font = displayFont(13)
            alert.accessoryView = input
            alert.window.initialFirstResponder = input
            alert.addButton(withTitle: saved ? "Replace" : "Save")
            alert.addButton(withTitle: "Cancel")
            if saved { alert.addButton(withTitle: "Remove…") }
            defer { input.stringValue = "" }
            let result = alert.runModal()
            if result == .alertThirdButtonReturn && saved {
                let confirm = NSAlert()
                confirm.messageText = "Remove the Saturn key from Keychain?"
                confirm.addButton(withTitle: "Cancel")
                confirm.addButton(withTitle: "Remove")
                if confirm.runModal() == .alertSecondButtonReturn { try SaturnSession.shared.replace(with: nil) }
            } else if result == .alertFirstButtonReturn {
                let key = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    let warning = NSAlert()
                    warning.messageText = "Enter a single API key without spaces."
                    warning.runModal()
                    return
                }
                try SaturnSession.shared.replace(with: Data(key.utf8))
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

enum SaturnLauncher {
    static func run(session: SaturnSession, question: Data, model: String?, columns: Int,
                    channel: FileHandle) -> Int32 {
        func fail(_ message: String) -> Int32 {
            try? channel.write(contentsOf: Data(("Saturn · " + message + "\n").utf8))
            return 1
        }
        guard let script = Bundle.main.url(forResource: "saturn", withExtension: "py", subdirectory: "zsh"),
              let user = getpwuid(getuid()) else { return fail("Cannot locate the bundled assistant.") }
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
