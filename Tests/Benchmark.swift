import AppKit
import SwiftTerm

// Build in the isolated SHELL_CHECK environment, with release optimization.
// Measure submission to Core Animation, not the physical display's refresh.
func checkShell(_ view: Console) {
    func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    func report(_ name: String, _ samples: [Double]) {
        let values = samples.sorted()
        let p95 = Int(ceil(Double(values.count) * 0.95)) - 1
        print(name, String(format: "median %.2f ms, p95 %.2f ms", values[values.count / 2], values[p95]))
    }
    setbuf(stdout, nil)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let window = view.window!
    crtProfile = .balanced
    BackgroundOpacity.current = .translucent
    view.applyOpacity()
    view.applyAppearance()
    view.toggleBrowser()
    view.toggleConnections()
    for i in 1...8 {
        let path = root.appendingPathComponent("project-\(i)")
        for j in 0..<60 {
            try! FileManager.default.createDirectory(
                at: path.appendingPathComponent("dir-\(j)"),
                withIntermediateDirectories: true)
        }
        view.openTab(path.path)
        wait(0.1)
    }
    wait(1)
    func measure(_ tabs: Int) {
        var selection = [Double](), submission = [Double]()
        for i in 0..<(tabs + 40) {
            let start = CACurrentMediaTime()
            view.select(1 + i % tabs)
            let selected = CACurrentMediaTime()
            window.displayIfNeeded()
            CATransaction.flush()
            let submitted = CACurrentMediaTime()
            if i >= tabs {
                precondition(window.firstResponder === view.shell.terminal)
                let scroll = view.browser!.subviews.compactMap { $0 as? NSScrollView }.first!
                precondition((scroll.documentView as! NSOutlineView).numberOfRows == 60)
                selection.append((selected - start) * 1000)
                submission.append((submitted - start) * 1000)
            }
            wait(0.045)
        }
        report("\(tabs) tabs, selection", selection)
        report("\(tabs) tabs, submission", submission)
    }
    measure(2)
    let output = String(repeating: "build output   /tmp/example.swift   1024 bytes\r\n", count: 5_000)
    for session in view.sessions.dropFirst() { session.terminal.feed(text: output) }
    wait(1)
    measure(8)
    view.select(0)
    wait(0.3)
    let terminal = view.shell.terminal
    var echo = [Double]()
    var expected = ""
    for letter in "abcdefghijklmnopqrstuvwxyz" {
        let start = CACurrentMediaTime()
        expected.append(letter)
        terminal.send(txt: String(letter))
        while !terminal.visibleRowsText(0..<100).contains(where: { $0.contains(expected) }) {
            if CACurrentMediaTime() - start > 3 { fatalError("Timed out waiting for PTY echo") }
            wait(0.001)
        }
        echo.append((CACurrentMediaTime() - start) * 1000)
        wait(0.04)
    }
    report("PTY send to parsed echo", echo)
    view.sessions.forEach { $0.terminal.terminate() }
    try! FileManager.default.removeItem(at: root)
    exit(0)
}
