import AppKit
import SwiftTerm

// Persist only directories and geometry. Restoring never replays input.
indirect enum PaneLayout: Codable, Equatable {
    case leaf(String)
    case pair(Bool, Double, PaneLayout, PaneLayout)

    func build(in console: Console) -> NSView {
        switch self {
        case .leaf(let directory):
            return Shell(directory: directory, console: console)
        case .pair(let vertical, let ratio, let first, let second):
            return Divider(
                first.build(in: console), second.build(in: console), vertical: vertical, ratio: ratio)
        }
    }
}

extension NSView {
    var panes: [Shell] {
        if let shell = self as? Shell { return [shell] }
        return (self as? Divider)?.arrangedSubviews.flatMap { $0.panes } ?? []
    }
    var paneLayout: PaneLayout {
        if let split = self as? Divider, split.arrangedSubviews.count == 2 {
            let views = split.arrangedSubviews
            let ratio =
                split.length(views[0].frame) / max(1, split.length(split.bounds) - split.dividerThickness)
            return .pair(split.isVertical, ratio, views[0].paneLayout, views[1].paneLayout)
        }
        return .leaf((self as? Shell)?.directory ?? NSHomeDirectory())
    }
}

final class Divider: NSSplitView, NSSplitViewDelegate {
    override var dividerColor: NSColor { inkColor.withAlphaComponent(0.28) }
    func length(_ rect: NSRect) -> CGFloat { isVertical ? rect.width : rect.height }
    init(_ first: NSView, _ second: NSView, vertical: Bool, ratio: Double = 0.5) {
        super.init(frame: first.frame)
        isVertical = vertical
        dividerStyle = .thin
        delegate = self
        addArrangedSubview(first)
        addArrangedSubview(second)
        adjustSubviews()
        setPosition(length(bounds) * ratio, ofDividerAt: 0)
    }
    required init?(coder: NSCoder) { fatalError() }
    func splitView(
        _ splitView: NSSplitView, constrainSplitPosition proposedPosition: CGFloat, ofSubviewAt index: Int
    ) -> CGFloat {
        let limit = min(length(bounds) / 2, isVertical ? 170 : 90)
        return min(max(limit, proposedPosition), length(bounds) - limit)
    }
    func splitView(
        _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        proposedEffectiveRect.insetBy(dx: isVertical ? -4 : 0, dy: isVertical ? 0 : -4)
    }
}

struct Workspace: Codable, Equatable {
    var layouts: [PaneLayout]
    var focus: [Int]
    var selected: Int
    var names: [String?]?
    var sidebar: Bool?
    var connections: Bool?
    var width: Double?
    var frame: String?
}

final class SessionTab {
    var root: NSView
    var active: Shell
    var title: String?
    init(_ view: NSView, index: Int = 0) {
        root = view
        let all = view.panes
        active = all.indices.contains(index) ? all[index] : all[0]
    }
}

extension Console {
    var tab: SessionTab { tabs[selected] }
    var shell: Shell { tab.active }
    var sessions: [Shell] { tabs.flatMap { $0.root.panes } }

    func remember(_ path: String) {
        guard !testing, path != NSHomeDirectory() else { return }
        let store = UserDefaults.standard
        let old = store.stringArray(forKey: "recent") ?? []
        store.set(Array(([path] + old.filter { $0 != path }).prefix(36)), forKey: "recent")
    }

    func installShell(state: Workspace?, directory: String = NSHomeDirectory()) {
        if let state,
            state.layouts.indices.contains(state.selected), state.layouts.count == state.focus.count
        {
            browserWidth = min(440, max(180, state.width == 256 ? 225 : (state.width ?? 225)))
            for (layout, index) in zip(state.layouts, state.focus) {
                let view = layout.build(in: self)
                view.frame = shellFrame
                view.isHidden = true
                tabs.append(SessionTab(view, index: index))
                if let names = state.names, names.indices.contains(tabs.count - 1) {
                    tabs.last?.title = names[tabs.count - 1]
                }
                addSubview(view)
                for pane in view.panes { pane.focus() }
            }
            select(state.selected)
            if state.sidebar == true { toggleBrowser() }
            if state.connections == true { toggleConnections() }
        } else {
            openTab(directory)
        }
        refresh()
    }

    func snapshot() -> Workspace {
        Workspace(
            layouts: tabs.map { $0.root.paneLayout },
            focus: tabs.map { t in t.root.panes.firstIndex(where: { $0 === t.active }) ?? 0 },
            selected: selected, names: tabs.map { $0.title }, sidebar: browser != nil, connections: connections == nil ? nil : true,
            width: browserWidth, frame: window?.frameDescriptor)
    }

    func openTab(_ directory: String, ssh: String? = nil) {
        let pane = Shell(directory: directory, console: self)
        pane.initialSSH = ssh
        tabs.append(SessionTab(pane))
        addSubview(pane)
        select(tabs.count - 1)
        remember(directory)
    }

    func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        selected = index
        for (i, t) in tabs.enumerated() {
            t.root.isHidden = i != index
            if i == index { t.root.frame = shellFrame }
        }
        tab.root.panes.forEach { $0.unread = false }
        activate(shell)
    }

    func activate(_ pane: Shell, focus: Bool = true) {
        guard !tabs.isEmpty, tab.root.panes.contains(where: { $0 === pane }) else { return }
        closePreview(focus: false)
        tab.active = pane
        connections?.sync()
        browser?.sync()
        if focus { pane.focus() }
        syncMeters()
        let split = tab.root is Divider
        for item in tab.root.panes {
            item.layer?.borderWidth = split && item === pane ? 1 : 0
            item.layer?.borderColor = inkColor.withAlphaComponent(0.42).cgColor
        }
        needsDisplay = true
    }

    @objc func focusShell() { closePreview(focus: false); shell.focus(restart: true) }
    @objc func newTab() {
        shell.updateDirectory()
        openTab(shell.directory)
    }
    @objc func switchTab(_ sender: NSMenuItem) {
        select(sender.tag >= 10 ? sender.tag - 10 : (selected + sender.tag + tabs.count) % tabs.count)
    }
    @objc func switchPane(_ sender: NSMenuItem) {
        let panes = tab.root.panes
        let index = panes.firstIndex(where: { $0 === shell }) ?? 0
        activate(panes[(index + sender.tag + panes.count) % panes.count])
    }

    // Rebuild only the replaced branch, leaving live PTYs and scrollback intact.
    private func replace(_ old: NSView, with make: () -> NSView) {
        let parent = old.superview as? Divider
        let index = parent?.arrangedSubviews.firstIndex(of: old) ?? 0
        let frame = old.frame
        old.removeFromSuperview()
        let view = make()
        view.frame = frame
        if let parent {
            parent.insertArrangedSubview(view, at: index)
            parent.adjustSubviews()
        } else {
            tab.root = view
            addSubview(view)
        }
    }

    @objc func split(_ sender: NSMenuItem) {
        let old = shell
        let vertical = sender.tag == 0
        guard vertical ? old.bounds.width >= 350 : old.bounds.height >= 185 else {
            NSSound.beep()
            return
        }
        old.updateDirectory()
        let new = Shell(directory: old.directory, console: self)
        replace(old) { Divider(old, new, vertical: vertical) }
        activate(new)
    }

    func approveClose(_ panes: [Shell]) -> Bool {
        let count = panes.filter { $0.busy }.count
        guard count > 0 else { return true }
        let alert = NSAlert()
        alert.messageText = "Close running sessions?"
        alert.informativeText = "Closing will disconnect jobs in \(count) active shell(s)."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Close Anyway")
        return alert.runModal() == .alertSecondButtonReturn
    }
    @objc func closePane() {
        if previewView != nil { closePreview(); return }
        let old = shell
        guard let parent = old.superview as? Divider,
            let sibling = parent.arrangedSubviews.first(where: { $0 !== old })
        else {
            closeTab()
            return
        }
        guard approveClose([old]) else { return }
        replace(parent) {
            sibling.removeFromSuperview()
            return sibling
        }
        old.terminal.terminate()
        activate(sibling.panes[0])
    }
    @objc func closeTab() {
        if tabs.count == 1 {
            window?.performClose(nil)
            return
        }
        guard approveClose(tab.root.panes) else { return }
        tab.root.panes.forEach { $0.updateDirectory() }
        closedTabs.append(
            (tab.root.paneLayout, tab.root.panes.firstIndex(where: { $0 === shell }) ?? 0, tab.title))
        if closedTabs.count > 15 { closedTabs.removeFirst() }
        let old = tabs.remove(at: selected)
        old.root.removeFromSuperview()
        old.root.panes.forEach { $0.terminal.terminate() }
        select(min(selected, tabs.count - 1))
    }

    @objc func resizeText(_ sender: NSMenuItem) {
        fontSize = sender.tag == 0 ? defaultFontSize : min(28, max(11, fontSize + CGFloat(sender.tag)))
        sessions.forEach { $0.setSize(fontSize) }
        if !testing { UserDefaults.standard.set(Double(fontSize), forKey: profileKey("fontSize")) }
    }
    @objc func find(_ sender: NSMenuItem) {
        if let source = previewView as? SourceViewer {
            source.find(sender)
        } else if previewView == nil {
            shell.terminal.performFindPanelAction(sender)
        }
    }
    @objc func clearScreen() {
        shell.terminal.clearScrollback()
        if shell.atPrompt { shell.terminal.send(txt: "\u{c}") }
    }
}
