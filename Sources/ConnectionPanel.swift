import AppKit

extension Console {
    @objc func toggleConnections() {
        if let connections {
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

final class ConnectionPanel: NSScrollView {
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
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        list.panel = self
        documentView = list
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        list.fit(contentSize)
    }

    func refresh() {
        guard let console else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !discovering && now >= nextDiscovery && !testing {
            discovering = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = ConnectionDirectory.load()
                DispatchQueue.main.async {
                    guard let self else { return }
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
                  now >= due[pid, default: 0], pending.insert(pid).inserted else { continue }
            DispatchQueue.global(qos: .utility).async { [weak self, weak pane] in
                let connected = FileManager.default.fileExists(atPath: control.path)
                let sample = connected ? RemoteMeters.read(control) : nil
                DispatchQueue.main.async {
                    guard let self else { return }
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
                guard let self else { return }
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
            let host = directory.hosts.first { $0.name.lowercased() == title }
                ?? directory.hosts.first { $0.address == address }
            let name = host?.name ?? (title.isEmpty ? (address.isEmpty ? shell.program : address) : shell.sshHost)
            if let host { used.insert(host.name) }
            rows.append(.active(pid, name, reading, readings[pid], console.shell === shell))
        }
        if !rows.isEmpty { rows.insert(.heading("ACTIVE", rows.count), at: 0) }
        let available = directory.available(excluding: used, showAll: showAll)
        if available.total <= 3 { showAll = false }
        if available.total > 0 {
            rows.append(.heading("AVAILABLE", available.total))
            rows += available.visible.map(ConnectionList.Row.host)
            if available.total > 3 { rows.append(.more(showAll)) }
        } else if rows.isEmpty {
            rows.append(.note(discovering ? "Reading hosts…" : "No available hosts"))
        }
        list.rows = rows
        list.fit(contentSize)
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
    }
    @objc private func disconnect(_ sender: NSMenuItem) {
        guard let pid = sender.representedObject as? pid_t,
              let pane = console?.sessions.first(where: { $0.connectionPID == pid }) else { return }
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
    enum Row {
        case heading(String, Int)
        case active(pid_t, String, NetworkReading?, RemoteMeters?, Bool)
        case host(ConnectionDirectory.Host)
        case more(Bool)
        case note(String)

        var height: CGFloat {
            switch self {
            case let .active(_, _, _, meters, _): return meters == nil ? 38 : 106
            case .heading: return 30
            default: return 32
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
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        hoverY = convert(event.locationInWindow, from: nil).y
        needsDisplay = true
    }
    override func mouseExited(with event: NSEvent) { hoverY = nil; needsDisplay = true }

    func fit(_ size: NSSize) {
        let used = rows.reduce(CGFloat(0)) { $0 + $1.height }
        let target = NSSize(width: size.width, height: max(size.height, used))
        if frame.size != target { setFrameSize(target) }
    }

    private func label(_ value: String, _ y: CGFloat, right: Bool = false, alpha: CGFloat = 1,
                       reserve: CGFloat = 0, size: CGFloat = 12) {
        let style = NSMutableParagraphStyle()
        style.alignment = right ? .right : .left
        style.lineBreakMode = .byTruncatingTail
        (value as NSString).draw(in: NSRect(x: 9, y: y, width: max(0, bounds.width - 18 - reserve), height: 21),
            withAttributes: [.font: displayFont(size), .foregroundColor: inkColor.withAlphaComponent(alpha),
                             .paragraphStyle: style])
    }

    override func draw(_ dirtyRect: NSRect) {
        var y: CGFloat = 0
        for row in rows {
            defer { y += row.height }
            guard y < dirtyRect.maxY && y + row.height > dirtyRect.minY else { continue }
            let hover = hoverY.map { $0 >= y && $0 < y + row.height } ?? false
            switch row {
            case let .heading(title, count):
                label(title, y + 2, alpha: 0.78)
                label(String(count), y + 2, right: true, alpha: 0.7)
            case let .note(message): label(message, y + 7, alpha: 0.65)
            case let .more(open): label(open ? "Show less" : "Show more", y + 7, alpha: hover ? 1 : 0.72)
            case let .host(host):
                label(host.name, y + 6, reserve: 86, size: 13)
                label(hover ? "Connect ↗" : "SSH", y + 7, right: true, alpha: 0.76)
            case let .active(_, name, reading, meters, selected):
                let bottom = y + row.height - 10
                if selected {
                    inkColor.withAlphaComponent(0.8).setFill()
                    NSRect(x: 0, y: y, width: 7, height: 1).fill()
                    NSRect(x: 0, y: y, width: 1, height: 7).fill()
                    NSRect(x: bounds.width-7, y: bottom, width: 7, height: 1).fill()
                    NSRect(x: bounds.width-1, y: bottom-6, width: 1, height: 7).fill()
                }
                label(name, y+4, reserve: 82, size: 14)
                if hover { label("···", y+5, right: true, reserve: 55) }
                let delay = reading?.rtt.flatMap { $0 > 0 ? String(format: "%.0f ms", $0) : nil }
                label(delay ?? "—", y+5, right: true, alpha: 0.8)
                if let meters {
                    meter("CPU", meters.cpu, at: y+29)
                    meter("RAM", meters.ram, at: y+50)
                    meter(meters.gpu == nil ? "DISK" : "GPU", meters.gpu ?? meters.disk, at: y+71)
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
            NSRect(x: 50 + round(CGFloat(index) * pitch), y: y+4, width: floor(pitch)-1, height: 9).fill()
        }
    }

    private func click(_ event: NSEvent, context: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        var y = point.y
        for row in rows {
            if y < row.height {
                if context, case .host = row { return }
                panel?.select(row, menu: context || (point.x > bounds.width-72 && y < 26), point: point)
                return
            }
            y -= row.height
        }
    }
    override func mouseDown(with event: NSEvent) { click(event, context: event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { click(event, context: true) }
}
