import AppKit
import SwiftTerm
import UserNotifications

func displayFont(_ size: CGFloat, bold: Bool = false) -> NSFont {
    NSFont(name: bold ? "JetBrainsMono-Bold" : "JetBrainsMono-Regular", size: size)
        ?? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
}

final class PromptTerminal: LocalProcessTerminalView {
    lazy var afterglow = Afterglow(self)
    weak var owner: Shell?

    static func needsConfirmation(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            CharacterSet.newlines.contains($0) || ($0.value < 32 && $0.value != 9) || $0.value == 127
        }
    }
    override func paste(_ sender: Any) {
        guard let text = NSPasteboard.general.string(forType: .string), Self.needsConfirmation(text) else {
            super.paste(sender)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Paste into \(owner?.name ?? "terminal")?"
        alert.informativeText =
            "This paste contains line breaks or control characters and could run commands.\n\n"
            + String(text.prefix(420)) + (text.count > 420 ? "…" : "")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Paste")
        if alert.runModal() == .alertSecondButtonReturn { pasteText(text) }
    }
    override func mouseDown(with event: NSEvent) {
        owner?.activate()
        super.mouseDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard
            let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty,
            urls.allSatisfy({ $0.isFileURL && $0.path.rangeOfCharacter(from: .controlCharacters) == nil })
        else { return false }
        owner?.activate()
        send(txt: urls.map { Shell.quote($0.path) }.joined(separator: " ") + " ")
        return true
    }

    override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if !request.isExplicit, let owner, !owner.remote,
            let match = request.link.firstMatch(of: #/^(.+?):([0-9]+)(?::([0-9]+))?$/#),
            !match.1.contains("://"), request.isAllowedByDefaultPolicy(),
            let editor = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"].compactMap({
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }).first,
            let cli = ["code", "cursor"].map({
                editor.appendingPathComponent("Contents/Resources/app/bin/" + $0)
            }).first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        {
            let file = URL(
                fileURLWithPath: String(match.1),
                relativeTo: URL(fileURLWithPath: owner.directory, isDirectory: true)
            ).standardizedFileURL
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                return
            }
            let task = Process()
            task.executableURL = cli
            task.arguments = ["--goto", file.path + ":" + String(match.2) + ":" + String(match.3 ?? "1")]
            do { try task.run() } catch { super.requestOpenLink(source: source, request: request) }
        } else {
            super.requestOpenLink(source: source, request: request)
        }
    }

    override func resolveLocalLink(_ link: String, shellDirectory: URL?) -> TerminalLocalLinkResolution {
        guard let owner, !owner.remote, !link.hasPrefix("~") else {
            return owner?.remote == true ? .blocked : .useDefault
        }
        let path = link.replacingOccurrences(of: #":\d+(:\d+)?$"#, with: "", options: .regularExpression)
        return .file(
            URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: owner.directory, isDirectory: true))
                .standardizedFileURL)
    }
}

final class Shell: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        // A preview covers the entire workspace, including split terminals.
        guard console?.previewView == nil else { return nil }
        return super.hitTest(point)
    }

    let assist = CommandAssist()
    let livePrompt = SaturnPrompt()
    override func layout() {
        super.layout()
        if !assist.isHidden { assist.position() }
    }

    let terminal = PromptTerminal(
        frame: .init(x: 0, y: 0, width: 900, height: 500),
        font: displayFont(16), options: TerminalOptions(cursorStyle: .blinkBar, scrollback: 50_000))
    weak var console: Console?
    private(set) var directory: String
    var tmuxSession: String?
    var started = false
    var unread = false
    private var foreground: pid_t = 0
    private var began = Date()
    private(set) var program = ""
    private(set) var sshHost = ""
    var initialSSH: String?
    private(set) var sessionControl: SessionControl?
    var connectionPID: pid_t? {
        guard running, foreground > 0, ["ssh", "sftp", "scp"].contains(program),
              tcgetpgrp(terminal.process.childfd) == foreground else { return nil }
        if program == "ssh" { return foreground }
        var children = [pid_t](repeating: 0, count: 16)
        _ = proc_listchildpids(foreground, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
        var name = [CChar](repeating: 0, count: 64)
        return children.first { $0 > 0 && proc_name($0, &name, 64) > 0 && String(cString: name) == "ssh" }
    }
    private(set) var git: GitStatus?
    private var launched = Date()
    private let outputSignal = DispatchSource.makeUserDataOrSource(queue: .main)
    var remote: Bool { ["ssh", "mosh", "sftp"].contains(program) }
    var production: Bool {
        remote
            && sshHost.lowercased().split(whereSeparator: { "-._".contains($0) })
                .contains(where: { $0 == "prod" || $0 == "production" })
    }
    var name: String {
        if remote { return (production ? "PROD " : "") + program.uppercased() + " " + sshHost }
        if directory == NSHomeDirectory() { return "Home" }
        return URL(fileURLWithPath: directory).lastPathComponent
    }
    var running: Bool { started && terminal.process.running }
    var atPrompt: Bool { running && tcgetpgrp(terminal.process.childfd) == terminal.process.shellPid }
    var busy: Bool {
        guard running else { return false }
        let pid = terminal.process.shellPid
        let group = tcgetpgrp(terminal.process.childfd)
        if group > 0 && group != pid { return true }
        var children = [pid_t](repeating: 0, count: 16)
        return proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.stride)) > 0
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    init(directory: String, console: Console) {
        self.directory = directory
        self.console = console
        super.init(frame: console.shellFrame)
        terminal.owner = self
        terminal.processDelegate = self
        outputSignal.setEventHandler { [weak self] in
            guard let self, let console = self.console, !console.tabs.isEmpty,
                self.isHiddenOrHasHiddenAncestor, Date().timeIntervalSince(self.launched) > 1
            else { return }
            self.unread = true
        }
        outputSignal.resume()
        terminal.setProcessOutputHandler { [outputSignal] in outputSignal.or(data: 1) }
        terminal.registerForDraggedTypes([.fileURL])
        terminal.lineSpacing = preferredSpacing
        setSize(console.fontSize)
        terminal.findBarProvider = { FindBar() }
        terminal.highlightsAllSearchMatches = true
        applyPalette()
        terminal.autoresizingMask = [.width, .height]
        terminal.frame = bounds.insetBy(dx: 5, dy: 3)
        addSubview(terminal)
        addSubview(assist)
        assist.connect(self)
        addSubview(livePrompt)
        livePrompt.connect(self)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func applyPalette() {
        let palette = [
            0x171819, 0xff7867, 0x9dce86, 0xf3b950, 0x88b5db, 0xdca0bc, 0x8ccfc4, 0xd6d8da,
            0x939699, 0xff9682, 0xb5e799, 0xffd98e, 0xa4d2f9, 0xf5b5dc, 0xaff2db, 0xffffff,
        ]
        terminal.installColors(
            palette.map { rgb in
                SwiftTerm.Color(
                    red8: UInt16(rgb >> 16), green8: UInt16((rgb >> 8) & 255), blue8: UInt16(rgb & 255))
            })
        terminal.nativeBackgroundColor = screenColor.withAlphaComponent(BackgroundOpacity.current == .solid ? 1 : 0)
        terminal.nativeForegroundColor = inkColor
        terminal.caretColor = brightInk
        terminal.searchMatchBackgroundColor = surface(0.30)
        terminal.searchMatchForegroundColor = brightInk
        terminal.selectedTextBackgroundColor = inkColor
        terminal.selectedTextForegroundColor = screenColor
        terminal.minimumContrastRatio = 1
        terminal.updateColorScheme(.dark)
    }

    func setSize(_ size: CGFloat) {
        terminal.font = displayFont(size)
    }

    func updateDirectory() {
        guard running else { return }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(terminal.process.shellPid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return
        }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        if path.hasPrefix("/"), path != directory {
            directory = path
            terminal.invalidateLocalLinkResolution()
            console?.remember(path)
        }
    }

    private var nextDirectoryCheck = 0.0

    func poll() {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextDirectoryCheck || (!isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true) {
            updateDirectory()
            nextDirectoryCheck = now + 5
        }
        let group = tcgetpgrp(terminal.process.childfd)
        let pid = group == terminal.process.shellPid ? 0 : max(0, group)
        guard foreground != pid else { return }
        if foreground > 0, Date().timeIntervalSince(began) >= 10 {
            unread = isHiddenOrHasHiddenAncestor
            if !testing && (!NSApp.isActive || isHiddenOrHasHiddenAncestor || window?.isKeyWindow == false) {
                if UserDefaults.standard.bool(forKey: "notify") {
                    NSApp.requestUserAttention(.informationalRequest)
                }
                if UserDefaults.standard.bool(forKey: "banners") {
                    let content = UNMutableNotificationContent()
                    content.title = "phoshor"
                    content.body =
                        "A terminal job finished after \(Int(Date().timeIntervalSince(began))) seconds."
                    UNUserNotificationCenter.current().add(
                        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
                        withCompletionHandler: nil)
                }
            }
        }
        if foreground > 0 && program == "ssh" { sessionControl = nil }
        foreground = pid
        began = Date()
        var bytes = [CChar](repeating: 0, count: 1024)
        program = pid > 0 && proc_name(pid, &bytes, UInt32(bytes.count)) > 0 ? String(cString: bytes) : ""
    }

    func activate() {
        console?.activate(self)
    }

    // access(2) alone can succeed even when macOS blocks opening the directory.
    static func canStart(in path: String) -> Bool {
        guard path.hasPrefix("/"), access(path, R_OK | X_OK) == 0,
            let directory = opendir(path)
        else { return false }
        closedir(directory)
        return true
    }

    func focus(restart: Bool = false) {
        window?.makeFirstResponder(terminal)
        unread = false
        if !started || (restart && !running) {
            started = true
            launched = Date()
            if !Self.canStart(in: directory) {
                let missing = URL(fileURLWithPath: directory).lastPathComponent
                directory = NSHomeDirectory()
                terminal.feed(
                    text: "Cannot open " + missing.components(separatedBy: .controlCharacters).joined()
                        + ". Started in Home. Use ⌘O to choose a folder.\r\n")
            }
            var environment = Terminal.getEnvironmentVariables()
            let inherited = ProcessInfo.processInfo.environment
            for key in ["PATH", "SSH_AUTH_SOCK", "TMPDIR", "SHELL", "__CF_USER_TEXT_ENCODING", "OPENAI_API_KEY", "SATURN_MODEL"] {
                if let value = inherited[key] { environment.append(key + "=" + value) }
            }
            environment += ["TERM_PROGRAM=phoshor", "TERM_PROGRAM_VERSION=1.0.0"]

            if testing {
                let testHome = Bundle.main.bundleURL.appendingPathComponent("home")
                environment = ["HOME=" + testHome.path, "TERM=xterm-256color", "LANG=en_US.UTF-8"]
            }
            if let endpoint = SaturnSession.shared.environment() { environment.append(endpoint) }
            environment.append("PHOSHOR_ASSIST=" + assist.token)
            if let initialSSH, ConnectionDirectory.valid(initialSSH) {
                sessionControl = SessionControl()
                if let sessionControl { environment.append("PHOSHOR_CONTROL=" + sessionControl.path) }
                environment.append("PHOSHOR_CONNECT=" + initialSSH)
                self.initialSSH = nil
            }
            if let tmuxSession {
                environment.append("PROMPT_TMUX_SESSION=" + tmuxSession)
                self.tmuxSession = nil
            }
            if let startup = Bundle.main.url(forResource: "zsh", withExtension: nil) {
                environment.append("ZDOTDIR=\(startup.path)")
            }
            terminal.startProcess(
                executable: "/bin/zsh", args: ["-l"], environment: environment, currentDirectory: directory)
            console?.syncMeters()
        }
    }
}

extension Shell: LocalProcessTerminalViewDelegate {
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        assist.dismiss()
        program = ""
        sessionControl = nil
        git = nil
        console?.syncMeters()
        console?.needsDisplay = true
    }
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // A program can set the title. It is a visual hint only.
        if title == "phoshor" { sshHost = "" }
        let prefix = "Prompt-Branch:"
        if title.hasPrefix(prefix) {
            let status = GitStatus(title.dropFirst(prefix.count))
            guard status != git else { return }
            git = status
            if let console, !console.tabs.isEmpty, console.shell === self {
                console.browser?.reconcile()
                console.setNeedsDisplay(R(x: 0, y: 0, width: console.bounds.width, height: 69))
            }
        }
        if title.hasPrefix("Prompt-SSH:") {
            let host = String(title.dropFirst("Prompt-SSH:".count))
            if host.range(of: "^[a-zA-Z0-9_.-]+$", options: .regularExpression) != nil {
                sshHost = String(host.prefix(64))
            }
        }
    }
}
