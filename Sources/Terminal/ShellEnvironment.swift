import Foundation
import SwiftTerm

enum ShellEnvironment {
    static func make() -> [String] {
        if testing {
            let home = Bundle.main.bundleURL.appendingPathComponent("home")
            return ["HOME=" + home.path, "TERM=xterm-256color", "LANG=en_US.UTF-8"]
        }

        var values = Terminal.getEnvironmentVariables()
        let inherited = ProcessInfo.processInfo.environment
        for key in [
            "PATH", "SSH_AUTH_SOCK", "TMPDIR", "SHELL", "__CF_USER_TEXT_ENCODING", "OPENAI_API_KEY", "SATURN_MODEL",
        ] {
            if let value = inherited[key] { values.append(key + "=" + value) }
        }
        values.append("TERM_PROGRAM=phoshor")
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            values.append("TERM_PROGRAM_VERSION=" + version)
        }
        if let endpoint = SaturnSession.shared.environment() { values.append(endpoint) }
        return values
    }
}
