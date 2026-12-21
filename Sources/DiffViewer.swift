import AppKit

final class DiffPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) { close() }
}

enum DiffViewer {
    static func diff(_ file: URL) -> String {
        func run(_ args: [String]) -> (Int32, String) {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments =
                ["--no-optional-locks", "--literal-pathspecs", "-C", file.deletingLastPathComponent().path]
                + args
            process.standardOutput = pipe
            process.standardError = pipe
            do { try process.run() } catch { return (-1, error.localizedDescription) }
            var data = Data()
            let limit = 512 * 1024
            while data.count <= limit {
                let chunk = pipe.fileHandleForReading.readData(ofLength: 32768)
                if chunk.isEmpty { break }
                data.append(chunk)
            }
            pipe.fileHandleForReading.closeFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(decoding: data.prefix(limit), as: UTF8.self)
                    + (data.count > limit ? "\nPreview truncated" : "")
            )
        }
        let base = ["diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames"]
        let name = file.lastPathComponent
        if run(["ls-files", "--error-unmatch", "--", name]).0 != 0,
            (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        {
            return run(base + ["--no-index", "--", "/dev/null", name]).1
        }
        let staged = run(base + ["--cached", "--", name]).1
        let unstaged = run(base + ["--", name]).1
        return (staged.isEmpty ? "" : "STAGED\n" + staged + "\n")
            + (unstaged.isEmpty ? "" : "WORKING TREE\n" + unstaged)
    }

    private static func colorDiff(_ text: NSTextView) {
        let source = text.string as NSString
        var start = 0
        text.textStorage?.beginEditing()
        while start < source.length {
            let range = source.lineRange(for: NSRange(location: start, length: 0))
            let color: NSColor?
            switch source.character(at: start) {
            case 43: color = brightInk
            case 45: color = NSColor(srgbRed: 1, green: 0.47, blue: 0.34, alpha: 1)
            case 64: color = inkColor.withAlphaComponent(0.65)
            default: color = nil
            }
            if let color {
                text.textStorage?.addAttribute(.foregroundColor, value: color, range: range)
            }
            start = NSMaxRange(range)
        }
        text.textStorage?.endEditing()
    }

    static func open(_ file: URL, in window: NSWindow) {
        let panel = DiffPanel(
            contentRect: R(
                x: 0, y: 0, width: min(840, window.frame.width - 48),
                height: min(550, window.frame.height - 75)), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        panel.title = file.lastPathComponent + "    ·    Git Diff"
        panel.appearance = displayAppearance
        panel.isReleasedWhenClosed = false
        panel.delegate = DiffWindows.shared
        DiffWindows.shared.visible.insert(panel)
        let scroll = NSTextView.scrollableTextView()
        panel.contentView = scroll
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.backgroundColor = screenColor
        text.textColor = inkColor
        text.font = displayFont(14)
        text.textContainerInset = NSSize(width: 14, height: 14)
        text.string = "Loading…"
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let output = diff(file)
            DispatchQueue.main.async {
                let string = output.isEmpty ? "No changes" : output
                text.string = string
                colorDiff(text)
                text.scrollToBeginningOfDocument(nil)
            }
        }
    }
}

private final class DiffWindows: NSObject, NSWindowDelegate {
    static let shared = DiffWindows()
    var visible = Set<DiffPanel>()
    func windowWillClose(_ notification: Notification) {
        if let panel = notification.object as? DiffPanel { visible.remove(panel) }
    }
}
