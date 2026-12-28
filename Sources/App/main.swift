import AppKit
import SwiftTerm

#if SHELL_CHECK
    let testing = true
    try prepareTests()
    let appClipboard = TestEnvironment.clipboard
#else
    let testing = false
    var appClipboard: NSPasteboard { .general }
#endif
if CommandLine.arguments.dropFirst().elementsEqual(["--codex-event"]) { CodexChannel.runHook(); exit(0) }
if CommandLine.arguments.dropFirst().elementsEqual(["--saturn"]) { exit(SaturnSession.send()) }
UserDefaults.standard.register(defaults: ["phosphorVariation": true, "commandAssist": true])
let app = NSApplication.shared

let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let menu = NSMenu()
func submenu(_ name: String) -> NSMenu {
    let sub = NSMenu(title: name)
    menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
    return sub
}
func command(
    _ menu: NSMenu, _ label: String, _ key: String, _ action: Selector, _ tag: Int = 0,
    _ flags: NSEvent.ModifierFlags = .command
) {
    let item = menu.addItem(withTitle: label, action: action, keyEquivalent: key)
    item.identifier = NSUserInterfaceItemIdentifier("PromptCommand")
    item.keyEquivalentModifierMask = flags
    item.tag = tag
}
let appMenu = submenu("lumen")
command(appMenu, "Settings…", ",", #selector(Console.settings))
appMenu.addItem(.separator())
appMenu.addItem(withTitle: "Hide lumen", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
appMenu.addItem(
    withTitle: "Quit lumen", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let session = submenu("Session")
command(session, "Open Project…", "p", #selector(Console.projects))
command(session, "Open Folder…", "o", #selector(Console.chooseFolder))
command(session, "Command Palette…", "p", #selector(Console.commands), 0, [.command, .shift])
command(session, "Persistent Shell with tmux…", "", #selector(Console.tmux))
command(session, "Use tmux for New Tabs", "", #selector(Console.togglePersistentTabs(_:)))
session.items.last?.state = UserDefaults.standard.bool(forKey: "persistentTabs") ? .on : .off
command(session, "SSH Hosts…", "", #selector(Console.sshHosts))
command(session, "Reconnect SSH…", "", #selector(Console.reconnectSSH))
command(session, "Show Folder in Finder", "", #selector(Console.reveal))
session.addItem(.separator())
command(session, "New Tab", "t", #selector(Console.newTab))
command(session, "New Window", "n", #selector(Console.newWindow))
command(session, "Reopen Closed Tab", "t", #selector(Console.reopenTab), 0, [.command, .shift])
command(session, "Rename Tab…", "", #selector(Console.renameTab))
command(session, "Save Workspace…", "", #selector(Console.saveWorkspace))
command(session, "Open Workspace…", "", #selector(Console.openWorkspace))
command(session, "Focus or Restart Shell", "n", #selector(Console.focusShell), 0, [.command, .option])
command(session, "Split Side by Side", "d", #selector(Console.split(_:)))
command(session, "Split Top and Bottom", "d", #selector(Console.split(_:)), 1, [.command, .shift])
command(session, "Close Pane", "w", #selector(Console.closePane))
command(session, "Close Tab", "w", #selector(Console.closeTab), 0, [.command, .shift])
session.addItem(.separator())
command(session, "Previous Pane", "[", #selector(Console.switchPane(_:)), -1)
command(session, "Next Pane", "]", #selector(Console.switchPane(_:)), 1)
command(session, "Previous Tab", "[", #selector(Console.switchTab(_:)), -1, [.command, .shift])
command(session, "Next Tab", "]", #selector(Console.switchTab(_:)), 1, [.command, .shift])
let jump = NSMenu(title: "Go to Tab")
session.addItem(withTitle: "Go to Tab", action: nil, keyEquivalent: "").submenu = jump
for i in 1...9 { command(jump, "Tab \(i)", String(i), #selector(Console.switchTab(_:)), i + 9) }

let edit = submenu("Edit")
edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
edit.addItem(.separator())
command(edit, "Find…", "f", #selector(Console.find(_:)), Int(NSFindPanelAction.showFindPanel.rawValue))
command(edit, "Find in Project…", "f", #selector(Console.searchProject), 0, [.command, .shift])
command(edit, "Find Next", "g", #selector(Console.find(_:)), Int(NSFindPanelAction.next.rawValue))
command(
    edit, "Find Previous", "g", #selector(Console.find(_:)), Int(NSFindPanelAction.previous.rawValue),
    [.command, .shift])
command(
    edit, "Previous Command", String(UnicodeScalar(NSUpArrowFunctionKey)!),
    #selector(Console.jumpToPrompt(_:)), -1)
command(
    edit, "Next Command", String(UnicodeScalar(NSDownArrowFunctionKey)!), #selector(Console.jumpToPrompt(_:)),
    1)
command(edit, "Select Last Command Output", "a", #selector(Console.selectOutput), 0, [.command, .shift])
command(edit, "Clear Scrollback", "k", #selector(Console.clearScreen))
let viewMenu = submenu("View")
command(viewMenu, "Command Assist", "", #selector(Console.togglePreference(_:)), 4)
command(viewMenu, "Toggle File Browser", "b", #selector(Console.toggleBrowser))
command(viewMenu, "Toggle Connections", "b", #selector(Console.toggleConnections), 0, [.command, .option])
command(viewMenu, "Toggle Hidden Files", ".", #selector(Console.toggleHidden), 0, [.command, .shift])
viewMenu.addItem(.separator())
for (label, key, delta) in [("Larger Text", "+", 1), ("Smaller Text", "-", -1), ("Actual Size", "0", 0)] {
    command(viewMenu, label, key, #selector(Console.resizeText(_:)), delta)
}
viewMenu.addItem(.separator())
let opacityMenu = NSMenu(title: "Background Opacity")
viewMenu.addItem(withTitle: opacityMenu.title, action: nil, keyEquivalent: "").submenu = opacityMenu
for value in BackgroundOpacity.allCases {
    command(opacityMenu, "\(value.rawValue)%", "", #selector(Console.chooseOpacity(_:)), value.rawValue)
}
let profileMenu = NSMenu(title: "CRT Profile")
viewMenu.addItem(withTitle: profileMenu.title, action: nil, keyEquivalent: "").submenu = profileMenu
for profile in CRTProfile.allCases {
    command(profileMenu, profile.rawValue.capitalized, "", #selector(Console.chooseProfile(_:)))
    profileMenu.items.last?.representedObject = profile.rawValue
}
command(viewMenu, "Reading Mode", "r", #selector(Console.togglePreference(_:)), 0, [.command, .shift])
command(viewMenu, "Phosphor Variation", "", #selector(Console.togglePreference(_:)), 3)
command(viewMenu, "Soft Glow", "", #selector(Console.togglePreference(_:)), 1)
command(viewMenu, "Bounce Dock Icon After Long Jobs", "", #selector(Console.togglePreference(_:)), 2)
app.mainMenu = menu
Shortcuts.load()
app.servicesProvider = delegate
NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
    SaturnSession.shared.stop()
}
delegate.restore()
if !testing { app.activate(ignoringOtherApps: true) }
let timer = Timer(timeInterval: 1, repeats: true) { _ in
    delegate.consoles.forEach { $0.refresh() }
    MainActor.assumeIsolated {
        if !testing && FeishuInbox.shared.banners { FeishuInbox.shared.tick() }
    }
    delegate.checkpoint()
}
timer.tolerance = 0.15
RunLoop.main.add(timer, forMode: .common)
#if SHELL_CHECK
    let window = delegate.windows[0]
    checkShell(window.terminalConsole)
#endif
app.run()
