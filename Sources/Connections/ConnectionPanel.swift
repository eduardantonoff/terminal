import AppKit
import SwiftUI

extension Console {
    @objc func toggleConnections() {
        if let connections {
            connections.thread.close()
            connections.removeFromSuperview()
            self.connections = nil
        } else {
            let panel = ConnectionPanel(self)
            connections = panel
            addSubview(panel)
            panel.refresh()
        }
        needsLayout = true
    }
}

final class ConnectionPanel: NSView {
    override var isFlipped: Bool { true }
    private let scroll = NSScrollView()
    private let local = LocalMeters()
    let thread: FeishuThread
    private let messages: NSHostingView<FeishuSidebar>
    private weak var console: Console?
    private let list = ConnectionList()
    private var directory = ConnectionDirectory(config: "")
    private var network = [pid_t: NetworkReading]()
    private var readings = [pid_t: RemoteMeters]()
    private var pending = Set<pid_t>()
    private var due = [pid_t: TimeInterval]()
    private var nextDiscovery = 0.0
    private var discovering = false
    private var sampling = false
    private var nextSample = 0.0
    private var showAll = false
    private var lastPIDs = [pid_t]()

    init(_ console: Console) {
        self.console = console
        thread = FeishuThread(console: console)
        messages = NSHostingView(rootView: FeishuSidebar(thread: thread))
        super.init(frame: .zero)
        scroll.drawsBackground = false
        list.panel = self
        scroll.documentView = list
        addSubview(scroll)
        messages.sizingOptions = []
        addSubview(messages)
        addSubview(local)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let height = LocalMeters.height
        local.frame = R(x: 9, y: bounds.height - height, width: max(0, bounds.width - 18), height: height)
        let space = max(0, local.frame.minY - 12)
        let hosts = min(list.usedHeight, max(0, min(floor(space * 0.4), space - 166)))
        scroll.frame = R(x: 0, y: 0, width: bounds.width, height: hosts)
        list.fit(scroll.contentSize)
        messages.frame = R(x: 0, y: hosts + 14, width: bounds.width, height: max(0, space - hosts - 14))
    }

    private var generation = 0
    private var samplingLocal = false

    func resetReadings() {
        generation += 1
        samplingLocal = false
        network.removeAll()
        readings.removeAll()
        due.removeAll()
        pending.removeAll()
        sampling = false
        discovering = false
        nextDiscovery = 0
        nextSample = 0
        sync()
    }

    func refresh() {
        thread.tick()
        let generation = self.generation
        guard let console else { return }
        if !samplingLocal {
            samplingLocal = true
            SystemStats.request { [weak self] sample in
                guard let self, self.generation == generation else { return }
                self.samplingLocal = false
                self.local.update(sample)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !discovering && now >= nextDiscovery && !testing {
            discovering = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = ConnectionDirectory.load()
                DispatchQueue.main.async {
                    guard let self, self.generation == generation else { return }
                    self.directory = result
                    self.nextDiscovery = ProcessInfo.processInfo.systemUptime + 15
                    self.discovering = false
                    self.sync()
                }
            }
        }
        let sessions = console.sessions.compactMap { pane in pane.connectionPID.map { ($0, pane) } }
        let pids = sessions.map { $0.0 }
        readings = readings.filter { pids.contains($0.key) }
        due = due.filter { pids.contains($0.key) }
        if list.rows.isEmpty || lastPIDs != pids { nextSample = 0; sync() }
        lastPIDs = pids
        for (pid, pane) in sessions {
            guard pane.program == "ssh", let control = pane.sessionControl,
                now >= due[pid, default: 0], pending.insert(pid).inserted
            else { continue }
            DispatchQueue.global(qos: .utility).async { [weak self, weak pane] in
                let connected = FileManager.default.fileExists(atPath: control.path)
                let sample = connected ? RemoteMeters.read(control) : nil
                DispatchQueue.main.async {
                    guard let self, self.generation == generation else { return }
                    self.pending.remove(pid)
                    guard pane?.sessionControl === control, pane?.connectionPID == pid else { return }
                    self.readings[pid] = sample
                    self.due[pid] = ProcessInfo.processInfo.systemUptime + (connected && sample == nil ? 12 : 3)
                    self.sync()
                }
            }
        }
        guard !pids.isEmpty, !sampling, now >= nextSample else { return }
        sampling = true
        nextSample = now + 3
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = NetworkReading.sample(pids)
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.sampling = false
                self.network = result
                self.sync()
            }
        }
    }

    func sync() {
        guard let console, !console.tabs.isEmpty else { return }
        var rows = [ConnectionList.Row]()
        var used = Set<String>()
        for shell in console.sessions {
            guard let pid = shell.connectionPID else { continue }
            let reading = network[pid]
            let address = reading?.address ?? ""
            let title = shell.sshHost.lowercased()
            let host =
                directory.hosts.first { $0.name.lowercased() == title }
                ?? directory.hosts.first { $0.address == address }
            let name = host?.name ?? (title.isEmpty ? (address.isEmpty ? shell.program : address) : shell.sshHost)
            if let host { used.insert(host.name) }
            rows.append(.active(pid, name, reading, readings[pid], console.shell === shell))
        }
        let available = directory.available(excluding: used, showAll: showAll)
        if available.total <= 3 { showAll = false }
        if available.total > 0 {
            rows += available.visible.map(ConnectionList.Row.host)
            if available.total > 3 { rows.append(.more(showAll)) }
        } else if rows.isEmpty {
            rows.append(.note(discovering ? "Reading hosts…" : "No available hosts"))
        }
        guard rows != list.rows else { return }
        list.rows = rows
        needsLayout = true
        list.fit(scroll.contentSize)
        list.needsDisplay = true
    }

    fileprivate func select(_ row: ConnectionList.Row, menu: Bool, point: NSPoint) {
        guard let console else { return }
        switch row {
        case .more:
            showAll.toggle()
            sync()
        case let .host(host):
            guard ConnectionDirectory.valid(host.name) else { return }
            console.openTab(NSHomeDirectory(), ssh: host.name)
        case let .active(pid, name, reading, _, _):
            if !menu { focus(pid); return }
            let choices = NSMenu()
            func add(_ title: String, _ action: Selector, _ value: Any) {
                let item = choices.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = value
            }
            add("Switch to session", #selector(switchTo(_:)), pid)
            if let address = reading?.address { add("Copy IP · \(address)", #selector(copyIP(_:)), address) }
            choices.addItem(.separator())
            add("Disconnect…", #selector(disconnect(_:)), pid)
            choices.title = name
            choices.popUp(positioning: nil, at: point, in: list)
        default: break
        }
    }

    private func focus(_ pid: pid_t) {
        guard let console else { return }
        for (index, tab) in console.tabs.enumerated() {
            if let pane = tab.root.panes.first(where: { $0.connectionPID == pid }) {
                console.select(index)
                console.activate(pane)
                return
            }
        }
    }

    @objc private func switchTo(_ sender: NSMenuItem) {
        if let pid = sender.representedObject as? pid_t { focus(pid) }
    }
    @objc private func copyIP(_ sender: NSMenuItem) {
        guard let address = sender.representedObject as? String else { return }
        appClipboard.clearContents()
        appClipboard.setString(address, forType: .string)
    }
    @objc private func disconnect(_ sender: NSMenuItem) {
        guard let pid = sender.representedObject as? pid_t,
            let pane = console?.sessions.first(where: { $0.connectionPID == pid })
        else { return }
        let alert = NSAlert()
        alert.messageText = "Disconnect \(sender.menu?.title ?? "session")?"
        alert.informativeText = "This ends the SSH connection and can interrupt transfers or remote jobs."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Disconnect")
        guard alert.runModal() == .alertSecondButtonReturn, pane.connectionPID == pid else { return }
        if kill(pid, SIGTERM) != 0 { NSSound.beep() }
    }
}

private final class ConnectionList: NSView {
    enum Row: Equatable {
        case active(pid_t, String, NetworkReading?, RemoteMeters?, Bool)
        case host(ConnectionDirectory.Host)
        case more(Bool)
        case note(String)

        var height: CGFloat {
            switch self {
            case let .active(_, _, _, meters, _):
                return SidebarStyle.rowHeight + 8 + (meters == nil ? 0 : 3 * FooterGrid.pitch)
            default: return SidebarStyle.rowHeight
            }
        }
    }

    weak var panel: ConnectionPanel?
    var rows = [Row]()
    override var isFlipped: Bool { true }

    private var hoverY: CGFloat?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner as? ConnectionList === self }.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        hoverY = convert(event.locationInWindow, from: nil).y
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { hoverY = nil; needsDisplay = true }

    var usedHeight: CGFloat { rows.reduce(CGFloat(0)) { $0 + $1.height } }

    func fit(_ size: NSSize) {
        let target = NSSize(width: size.width, height: max(size.height, usedHeight))
        if frame.size != target { setFrameSize(target) }
    }

    private static let lineHeight = ("Ag" as NSString).size(withAttributes: [.font: SidebarStyle.font]).height

    private func label(
        _ value: String, _ center: CGFloat, right: Bool = false, alpha: CGFloat = 1,
        reserve: CGFloat = 0
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = right ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        let rect = NSRect(
            x: 9, y: round(center - Self.lineHeight / 2),
            width: max(0, bounds.width - 18 - reserve), height: SidebarStyle.rowHeight)
        (value as NSString).draw(
            in: rect,
            withAttributes: [
                .font: SidebarStyle.font, .foregroundColor: inkColor.withAlphaComponent(alpha),
                .paragraphStyle: style,
            ])
    }

    override func draw(_ dirtyRect: NSRect) {
        var y: CGFloat = 0
        for row in rows {
            defer { y += row.height }
            guard y < dirtyRect.maxY && y + row.height > dirtyRect.minY else { continue }
            let hover = hoverY.map { $0 >= y && $0 < y + row.height } ?? false
            let center = y + SidebarStyle.rowHeight / 2
            switch row {
            case let .note(message): label(message, center, alpha: 0.65)
            case let .more(open): label(open ? "Show less" : "Show more", center, alpha: hover ? 1 : 0.72)
            case let .host(host):
                label(host.name, center, reserve: 66)
                label(hover ? "Connect ↗" : "SSH", center, right: true, alpha: 0.76)
            case let .active(_, name, reading, meters, selected):
                let bottom = y + row.height - 8
                if selected {
                    inkColor.withAlphaComponent(0.8).setFill()
                    NSRect(x: 0, y: y, width: 7, height: 1).fill()
                    NSRect(x: 0, y: y, width: 1, height: 7).fill()
                    NSRect(x: bounds.width - 7, y: bottom, width: 7, height: 1).fill()
                    NSRect(x: bounds.width - 1, y: bottom - 6, width: 1, height: 7).fill()
                }
                label(name, center, reserve: 82)
                if hover { label("···", center, right: true, reserve: 55) }
                let delay = reading?.rtt.flatMap { $0 > 0 ? String(format: "%.0f ms", $0) : nil }
                label(delay ?? "—", center, right: true, alpha: 0.8)
                if let meters {
                    meter("CPU", meters.cpu, at: center + FooterGrid.pitch)
                    meter("RAM", meters.ram, at: center + 2 * FooterGrid.pitch)
                    meter(
                        meters.gpu == nil ? "DISK" : "GPU", meters.gpu ?? meters.disk, at: center + 3 * FooterGrid.pitch
                    )
                }
            }
        }
    }

    private func meter(_ title: String, _ value: Int?, at y: CGFloat) {
        label(title, y, alpha: 0.82)
        label(value.map { "\($0)%" } ?? "—", y, right: true)
        let count = max(1, Int((bounds.width - 100) / 6))
        let pitch = max(2, (bounds.width - 100) / CGFloat(count))
        let level = CGFloat(value ?? 0) / 100 * CGFloat(count)
        for index in 0..<count {
            let fraction = max(0, min(1, level - CGFloat(index)))
            inkColor.withAlphaComponent(0.06 + 0.74 * fraction).setFill()
            NSRect(x: 50 + round(CGFloat(index) * pitch), y: y - 4.5, width: floor(pitch) - 1, height: 9).fill()
        }
    }

    private func click(_ event: NSEvent, context: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        var y = point.y
        for row in rows {
            if y < row.height {
                if context, case .host = row { return }
                panel?.select(
                    row, menu: context || (point.x > bounds.width - 72 && y < SidebarStyle.rowHeight), point: point)
                return
            }
            y -= row.height
        }
    }
    override func mouseDown(with event: NSEvent) { click(event, context: event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { click(event, context: true) }
}
