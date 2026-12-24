import AppKit

typealias P = CGPoint
typealias R = CGRect

final class Console: NSView, NSViewToolTipOwner {
    override var isFlipped: Bool { true }
    private let headerHeight: CGFloat = 69
    private var headerTracking: NSTrackingArea?
    var usesSystemTitlebar = false {
        didSet { refreshHeaderTracking() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        refreshHeaderTracking()
    }

    private func refreshHeaderTracking() {
        if let headerTracking { removeTrackingArea(headerTracking) }
        headerTracking = nil
        guard let window else { return }
        guard !usesSystemTitlebar, !window.styleMask.contains(.fullScreen) else {
            showWindowButtons(true)
            return
        }
        let header = R(x: 0, y: 0, width: bounds.width, height: headerHeight)
        let inside = header.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if inside { options.insert(.assumeInside) }
        let area = NSTrackingArea(rect: header, options: options, owner: self, userInfo: nil)
        headerTracking = area
        addTrackingArea(area)
        showWindowButtons(inside)
    }

    override func mouseEntered(with event: NSEvent) {
        if let headerTracking, event.trackingArea === headerTracking { showWindowButtons(true) }
        else { super.mouseEntered(with: event) }
    }

    override func mouseExited(with event: NSEvent) {
        if let headerTracking, event.trackingArea === headerTracking { showWindowButtons(false) }
        else { super.mouseExited(with: event) }
    }

    private func showWindowButtons(_ visible: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(type)?.alphaValue = visible ? 1 : 0
        }
    }

    private(set) var stats = SystemStats()
    var tabs: [SessionTab] = []
    var selected = 0
    var closedTabs: [(PaneLayout, Int, String?)] = []
    private var draggingTab: SessionTab?
    var fontSize = preferredFontSize
    weak var overlay: Glass?
    let backdrop = NSVisualEffectView()
    let tint = NSView()
    var preferences: [String] {
        ["reading", profileKey("softGlow"), "notify", "phosphorVariation", "commandAssist"]
    }
    @objc func chooseProfile(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let profile = CRTProfile(rawValue: key),
            profile != crtProfile else { return }
        crtProfile = profile
        if !testing { UserDefaults.standard.set(key, forKey: "crtProfile") }
        for console in delegate.consoles {
            if console.fontSize != preferredFontSize {
                console.fontSize = preferredFontSize
                console.sessions.forEach { $0.setSize(console.fontSize) }
            }
            console.applyAppearance()
        }
        updateChecks()
    }
    func updateChecks() {
        for item in opacityMenu.items {
            item.state = item.tag == BackgroundOpacity.current.rawValue ? .on : .off
        }
        for item in profileMenu.items {
            item.state = (item.representedObject as? String) == crtProfile.rawValue ? .on : .off
        }
        for item in viewMenu.items where item.action == #selector(togglePreference(_:)) {
            item.state = UserDefaults.standard.bool(forKey: preferences[item.tag]) ? .on : .off
        }
    }
    @objc func togglePreference(_ sender: NSMenuItem) {
        let key = preferences[sender.tag]
        let store = UserDefaults.standard
        store.set(!store.bool(forKey: key), forKey: key)
        for console in delegate.consoles {
            if key == "commandAssist" { console.sessions.forEach { $0.assist.dismiss() } }
            else { console.applyAppearance() }
        }
        updateChecks()
    }
    private let tabPitch: CGFloat = 24
    private var hits: [(rect: R, index: Int, tip: ToolTipTag)] = []
    private var indicators: [CALayer] = []

    func refresh() {
        sessions.forEach { $0.poll() }
        guard window?.occlusionState.contains(.visible) == true || testing else { return }
        browser?.sync()
        connections?.refresh()
        if crtProfile == .classic { overlay?.updateDrift() }
        stats = SystemStats.latest()
        meters.update(stats)
        syncMeters()
        setNeedsDisplay(R(x: 0, y: 0, width: bounds.width, height: 74))
    }

    let meters = MeterStrip()
    func syncMeters() { meters.isHidden = tabs.isEmpty || !shell.running }

    private let headerInk = NSColor(white: 0.80, alpha: 1)
    private let headerDetail = NSColor(white: 0.635, alpha: 1)
    var connections: ConnectionPanel?
    var browser: FileBrowser?
    var previewView: FilePreview?
    var previewPositions = [URL: NSPoint]()
    var browserWidth: CGFloat = 225
    private var contentArea: R {
        let padding: CGFloat = bounds.height < 500 ? 10 : 17
        return R(x: 28, y: headerHeight + padding, width: bounds.width - 56, height: bounds.height - 125 - 2 * padding)
    }
    private var panelWidth: CGFloat {
        connections == nil ? 0 : min(280, max(220, floor(contentArea.width * 0.29)))
    }
    var shellFrame: R {
        var area = contentArea
        if panelWidth > 0 { area.size.width -= panelWidth + 15 }
        if browser != nil {
            let offset = min(browserWidth, floor(area.width * 0.45)) + 15
            area.origin.x += offset
            area.size.width -= offset
        }
        return area
    }
    override func layout() {
        super.layout()
        meters.frame = R(x: 28, y: bounds.height - 56, width: max(0, bounds.width - 56), height: 52)
        var sidebar = contentArea
        sidebar.size.width = shellFrame.minX - sidebar.minX - 15
        browser?.frame = sidebar
        connections?.frame = R(x: contentArea.maxX - panelWidth, y: contentArea.minY,
                               width: panelWidth, height: contentArea.height)
        previewView?.frame = shellFrame
        for t in tabs where !t.root.isHidden { t.root.frame = shellFrame }
    }
    let clock: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.timeZone = .autoupdatingCurrent
        d.dateFormat = "HH:mm:ss"
        return d
    }()
    var c: CGContext { NSGraphicsContext.current!.cgContext }
    func text(
        _ s: String, _ x: Double, _ y: Double, _ size: Double = 14, _ a: Double = 1, bold: Bool = false,
        color: NSColor = inkColor
    ) {
        (s as NSString).draw(
            at: P(x: x, y: y),
            withAttributes: [
                .font: displayFont(size, bold: bold),
                .foregroundColor: color.withAlphaComponent(a),
            ])
    }
    func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double, _ a: Double = 0.42, _ width: Double = 1) {
        c.setStrokeColor(inkColor.withAlphaComponent(a).cgColor)
        c.setLineWidth(width)
        c.move(to: P(x: x, y: y))
        c.addLine(to: P(x: u, y: v))
        c.strokePath()
    }
    private let localDate: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.timeZone = .autoupdatingCurrent
        d.dateFormat = "EEE dd MMM"
        return d
    }()

    private var branchTip: NSView.ToolTipTag?
    private var branchFrame = NSRect.zero {
        didSet {
            guard branchFrame != oldValue else { return }
            if let branchTip { removeToolTip(branchTip) }
            branchTip = branchFrame.isEmpty ? nil : addToolTip(branchFrame, owner: self, userData: nil)
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
              userData data: UnsafeMutableRawPointer?) -> String {
        if let hit = hits.first(where: { $0.tip == tag }), tabs.indices.contains(hit.index) {
            let session = tabs[hit.index]
            let pane = session.active
            let name = pane.remote ? pane.name : session.title ?? pane.name
            return pane.running ? name : name + " · Exited"
        }
        guard tag == branchTip, !tabs.isEmpty, !shell.remote else { return "" }
        return shell.git?.branch ?? ""
    }

    private var branchGap: CGFloat { bounds.width < 740 ? 14 : 28 }

    private func drawBranch(at x: CGFloat, available: CGFloat) -> CGFloat {
        guard !shell.remote, let git = shell.git, available >= 60 else {
            branchFrame = .zero
            return x
        }
        ("\u{efa0}" as NSString).draw(at: P(x: x, y: 35), withAttributes: [
            .font: NSFont(name: "PromptLucide", size: 14) ?? displayFont(14), .foregroundColor: headerInk,
        ])
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        func row(_ label: NSAttributedString, y: CGFloat) -> CGFloat {
            let width = min(available - 24, ceil(label.size().width) + 2)
            label.draw(in: R(x: x + 24, y: y, width: width, height: 17))
            return width
        }
        let title = NSAttributedString(string: git.branch, attributes: [
            .font: displayFont(11), .kern: 0.45, .foregroundColor: headerInk, .paragraphStyle: style,
        ])
        let detail = NSMutableAttributedString(string: git.sync, attributes: [
            .font: displayFont(11), .kern: 0.2, .foregroundColor: headerDetail, .paragraphStyle: style,
        ])
        if let mark = git.sync.firstIndex(where: { "↑↓".contains($0) }) {
            detail.addAttribute(.foregroundColor, value: NSColor(white: 0.735, alpha: 1),
                                range: NSRange(mark..., in: git.sync))
        }
        let width = max(row(title, y: 27), row(detail, y: 45))
        branchFrame = R(x: x, y: 26, width: 24 + width, height: 36)
        return branchFrame.maxX + branchGap
    }

    private func drawTabs(start: CGFloat, end: CGFloat) {
        let capacity = max(1, Int((end - start) / tabPitch))
        let count = tabs.count > 1 ? min(tabs.count, capacity) : 0
        let first = min(max(selected - count / 2, 0), tabs.count - count)
        let width = tabPitch * CGFloat(count)
        let left = max(start, min(bounds.midX - width / 2, end - width))
        if hits.count != count || (count > 0 && (hits.first?.rect.minX != left || hits.first?.index != first)) {
            for hit in hits { removeToolTip(hit.tip) }
            hits = (0..<count).map { slot in
                let rect = R(x: left + CGFloat(slot) * tabPitch, y: 29, width: tabPitch, height: 30)
                return (rect, first + slot, addToolTip(rect, owner: self, userData: nil))
            }
        }
        while indicators.count > count { indicators.removeLast().removeFromSuperlayer() }
        if tabs.count == 1 {
            if shell.remote {
                let halfWidth = min(bounds.midX - start, end - bounds.midX)
                let label = String(shell.name.prefix(max(8, Int(halfWidth * 2 / 9))))
                text(
                    label, bounds.midX - CGFloat(label.count) * 4.5, 35, 15, 1, bold: true,
                    color: shell.production ? .systemRed : brightInk)
            }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (slot, hit) in hits.enumerated() {
            if slot == indicators.count {
                let dot = CALayer()
                dot.name = "Session indicator"
                dot.shadowOffset = .zero
                layer?.addSublayer(dot)
                indicators.append(dot)
            }
            let dot = indicators[slot]
            let session = tabs[hit.index]
            let current = hit.index == selected
            let unread = !current && session.root.panes.contains { $0.unread }
            let color = session.active.production ? NSColor.systemRed : brightInk
            let height: CGFloat = unread && reduceMotion ? 8 : 5
            dot.bounds = R(x: 0, y: 0, width: current ? 19 : height, height: height)
            dot.position = convertToLayer(P(x: hit.rect.midX, y: hit.rect.midY))
            dot.cornerRadius = height / 2
            dot.backgroundColor = color.cgColor
            dot.opacity = current || unread ? 1 : 0.48
            dot.shadowColor = color.cgColor
            dot.shadowOpacity = current || unread ? 0.7 : 0
            dot.shadowRadius = current ? 4 : 1.5
            if unread && !reduceMotion {
                if dot.animation(forKey: "pulse") == nil { dot.add(Self.softPulse(), forKey: "pulse") }
            } else {
                dot.removeAnimation(forKey: "pulse")
            }
        }
    }

    private static func softPulse() -> CAAnimationGroup {
        func wave(_ key: String, _ low: Double, _ high: Double) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = [low, high, low, low]
            animation.keyTimes = [0, 0.4, 0.85, 1]
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
            animation.duration = 2.2
            return animation
        }
        let pulse = CAAnimationGroup()
        pulse.animations = [wave("transform.scale", 1, 1.5), wave("shadowRadius", 1.5, 5),
                            wave("shadowOpacity", 0.35, 1)]
        pulse.duration = 2.2
        pulse.repeatCount = .infinity
        return pulse
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command), branchFrame.contains(point), !tabs.isEmpty,
            !shell.remote, let git = shell.git {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(git.branch, forType: .string)
            return
        }
        if let hit = hits.first(where: { $0.rect.contains(point) }), tabs.indices.contains(hit.index) {
            if hit.index != selected { select(hit.index) }
            if event.clickCount == 2 { renameTab() } else { draggingTab = tab }
        } else if point.y < headerHeight {
            window?.performDrag(with: event)
        }
    }
    override func mouseUp(with event: NSEvent) { draggingTab = nil }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let draggingTab, draggingTab === tab,
            let index = hits.first(where: { $0.rect.contains(point) })?.index,
            tabs.indices.contains(index), index != selected
        else { return }
        tabs.remove(at: selected)
        tabs.insert(draggingTab, at: index)
        select(index)
    }
    override func draw(_ dirtyRect: NSRect) {
        if BackgroundOpacity.current == .solid {
            screenColor.setFill()
            dirtyRect.fill()
        } else {
            NSColor.clear.setFill()
            dirtyRect.fill(using: .copy)
        }
        let right = bounds.width - 28
        let bottom = bounds.height - 56
        let now = Date()
        let stamp = clock.string(from: now)
        let date = localDate.string(from: now).uppercased()
        let digits = NSMutableAttributedString(string: stamp, attributes: [
            .font: displayFont(13), .kern: 0.6, .foregroundColor: headerInk,
        ])
        digits.addAttribute(.foregroundColor, value: headerDetail,
                            range: NSRange(location: digits.length - 3, length: 3))
        let day = NSAttributedString(string: date, attributes: [
            .font: displayFont(11), .kern: 0.25, .foregroundColor: headerDetail,
        ])
        let timeX = right - ceil(digits.size().width)
        let dateX = right - ceil(day.size().width)
        digits.draw(at: P(x: timeX, y: 25))
        day.draw(at: P(x: dateX, y: 45))
        line(28, headerHeight, right, headerHeight, 0.30, 1)
        line(28, bottom, right, bottom, 0.30, 1)

        guard !tabs.isEmpty else { return }
        let end = min(timeX, dateX) - 18
        let strip = tabs.count > 1 ? CGFloat(tabs.count) * tabPitch : 0
        let limit = min(bounds.midX - strip / 2, end - strip)
        let afterBranch = drawBranch(at: 28, available: min(560, limit - 28 - branchGap))
        drawTabs(start: afterBranch, end: end)
        if !shell.running {
            text("SHELL EXITED    ⌘ ⌥ N  RESTART", 28, bottom + 17, 14)
        }
    }
}
