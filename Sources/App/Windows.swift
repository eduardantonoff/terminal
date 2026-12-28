import AppKit
import SwiftTerm
import UserNotifications

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !testing else { return }
        UNUserNotificationCenter.current().delegate = self
        CodexMonitor.shared.start()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            let normal = self.pressure.data.contains(.normal)
            Shell.historyLimit = normal ? 50_000 : 10_000
            for pane in self.consoles.flatMap({ $0.sessions }) {
                if normal {
                    pane.restoreHistoryLimit()
                } else if pane.isHiddenOrHasHiddenAncestor {
                    pane.terminal.afterglow.reset()
                }
            }
        }
        pressure.resume()
    }

    private lazy var pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)

    @objc func willSleep(_ notification: Notification) {
        consoles.flatMap { $0.sessions }.forEach { $0.updateDirectory() }
        checkpoint()
    }

    @objc func didWake(_ notification: Notification) {
        for console in consoles where !console.tabs.isEmpty {
            console.sessions.forEach { $0.poll() }
            console.tabs.forEach { $0.browser?.reconcile() }
            console.connections?.resetReadings()
            console.refresh()
        }
    }
    private(set) var windows = [PromptWindow]()
    private var quitting = false
    private var previous: [Workspace]?
    var active: Console? {
        (NSApp.keyWindow as? PromptWindow)?.terminalConsole ?? windows.last?.terminalConsole
    }
    var consoles: [Console] { windows.map { $0.terminalConsole } }

    func restore() {
        let store = UserDefaults.standard
        if !testing, let states = Workspace.recover(from: store) {
            previous = states
            for state in states { create(state: state) }
        } else if !testing, let data = store.data(forKey: "workspace"),
            let legacy = try? JSONDecoder().decode(Workspace.self, from: data), legacy.isRestorable
        {
            create(state: legacy)
        } else {
            create()
        }
    }

    @discardableResult func create(state: Workspace? = nil, directory: String = NSHomeDirectory())
        -> PromptWindow
    {
        let window = PromptWindow(
            contentRect: R(x: 0, y: 0, width: 1160, height: 740),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        let console = window.terminalConsole
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.title = "lumen"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = displayAppearance
        window.contentView = console.makeDisplay()
        console.applyOpacity()
        window.contentMinSize = NSSize(width: 570, height: 360)
        window.center()
        if let frame = state?.frame {
            window.setFrame(from: frame)
        } else if let last = windows.last {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 20, y: last.frame.maxY - 20))
        } else if !testing {
            window.setFrameUsingName("PromptWindow")
        }
        windows.append(window)
        if testing { window.orderFrontRegardless() } else { window.makeKeyAndOrderFront(nil) }
        console.installShell(state: state, directory: directory)
        route(console)
        return window
    }
    func checkpoint() {
        guard !testing, !windows.isEmpty, windows.allSatisfy({ !$0.terminalConsole.tabs.isEmpty }) else {
            return
        }
        let states = consoles.map { $0.snapshot() }
        guard states != previous, states.allSatisfy(\.isRestorable), let data = try? JSONEncoder().encode(states) else {
            return
        }
        if let previous, let backup = try? JSONEncoder().encode(previous) {
            UserDefaults.standard.set(backup, forKey: "previousWindows")
        }
        UserDefaults.standard.set(data, forKey: "windows")
        previous = states
    }
    private func route(_ console: Console) {
        for group in [appMenu, session, jump, edit, viewMenu, profileMenu, opacityMenu] {
            for item in group.items where item.identifier?.rawValue == "PromptCommand" {
                item.target = console
            }
        }
        console.updateChecks()
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard !testing, let window = notification.object as? PromptWindow else { return }
        let c = window.terminalConsole
        if window.occlusionState.contains(.visible) && !window.isMiniaturized {
            c.applyAppearance()
            if !c.tabs.isEmpty { c.refresh() }
        } else {
            c.contentFilters = []
            c.overlay?.isHidden = true
        }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? PromptWindow else { return }
        route(window.terminalConsole)
        if !window.terminalConsole.tabs.isEmpty { window.terminalConsole.refresh() }
        window.terminalConsole.browser?.reconcile()
    }
    // Return the native buttons to AppKit before the full-screen transition.
    func windowWillEnterFullScreen(_ notification: Notification) {
        (notification.object as? PromptWindow)?.terminalConsole.usesSystemTitlebar = true
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        (window as? PromptWindow)?.terminalConsole.usesSystemTitlebar = false
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        (notification.object as? PromptWindow)?.terminalConsole.usesSystemTitlebar = false
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let c = (sender as? PromptWindow)?.terminalConsole else { return true }
        return c.approveClose(c.sessions)
    }
    func windowWillClose(_ notification: Notification) {
        guard !quitting, let window = notification.object as? PromptWindow else { return }
        if windows.count == 1 {
            window.terminalConsole.sessions.forEach { $0.updateDirectory() }
            checkpoint()
        }
        windows.removeAll { $0 === window }
        window.terminalConsole.sessions.forEach { $0.terminal.terminate() }
        if let active { route(active) }
        checkpoint()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if active?.approveClose(consoles.flatMap { $0.sessions }) == false { return .terminateCancel }
        quitting = true
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        CodexServer.shared.stop()
        let sessions = consoles.flatMap { $0.sessions }
        sessions.forEach { $0.updateDirectory() }
        checkpoint()
        sessions.forEach { $0.terminal.terminate() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.isFileURL {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue else {
                continue
            }
            if let active {
                active.openTab(url.path)
                active.window?.makeKeyAndOrderFront(nil)
            } else {
                create(directory: url.path)
            }
        }
    }
    @objc func openInLumen(
        _ board: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls =
            board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            ?? []
        application(NSApp, open: urls)
        NSApp.activate(ignoringOtherApps: true)
    }
}

extension Console {
    @objc func newWindow() {
        shell.updateDirectory()
        delegate.create(directory: shell.directory)
    }
    @objc func reopenTab() {
        guard let (layout, index, title) = closedTabs.popLast() else {
            NSSound.beep()
            return
        }
        let root = layout.build(in: self)
        let restored = SessionTab(root, index: index)
        restored.title = title
        tabs.append(restored)
        addSubview(root)
        root.panes.forEach { $0.focus() }
        select(tabs.count - 1)
    }
    @objc func renameTab() {
        let target = tab
        Picker(name: "Rename tab", initial: target.title ?? "") { [weak self] name in
            target.title = name.isEmpty ? nil : name
            self?.invalidateHeader()
        }.show(in: self)
    }
    @objc func saveWorkspace() {
        Picker(name: "Save workspace", initial: "") { [weak self] name in
            if !name.isEmpty { self?.saveWorkspace(named: name) }
        }.show(in: self)
    }
    private func saveWorkspace(named name: String) {
        let store = UserDefaults.standard
        var saved = store.dictionary(forKey: "projects") as? [String: Data] ?? [:]
        if saved[name] != nil {
            let alert = NSAlert()
            alert.messageText = "Replace “\(name)”?"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Replace")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        sessions.forEach { $0.updateDirectory() }
        do {
            saved[name] = try JSONEncoder().encode(snapshot())
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        store.set(saved, forKey: "projects")
    }
    @objc func openWorkspace() {
        guard window != nil else { return }
        let saved = UserDefaults.standard.dictionary(forKey: "projects") as? [String: Data] ?? [:]
        var choices = saved.keys.sorted().map { key in
            Picker.Choice(key) {
                guard let data = saved[key], let state = try? JSONDecoder().decode(Workspace.self, from: data),
                    state.isRestorable
                else {
                    let alert = NSAlert()
                    alert.messageText = "Could not restore “\(key)”"
                    alert.informativeText = "The saved layout is incomplete. Your current sessions are unchanged."
                    alert.runModal()
                    return
                }
                delegate.create(state: state)
            }
        }
        choices.append(Picker.Choice("Save current window…") { [weak self] in self?.saveWorkspace() })
        Picker("Workspaces", symbol: "rectangle.split.2x1", choices: choices).show(in: self)
    }
}
