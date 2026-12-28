import AppKit

typealias P = CGPoint
typealias R = CGRect

enum SidebarStyle {
    static let font = NSFont(name: "JetBrainsMono-Thin", size: 10) ?? displayFont(10)
    static let rowHeight: CGFloat = 25
}

final class Console: NSView, NSViewToolTipOwner {
    override var isFlipped: Bool { true }
    private let headerHeight: CGFloat = 26
    private var headerTracking: NSTrackingArea?
    var usesSystemTitlebar = false {
        didSet {
            refreshHeaderTracking()
            needsDisplay = true
        }
    }

    private var sessionCenterY: CGFloat {
        // The first row's visible lettering starts about 4 pt inside the content views.
        let firstTextY = contentArea.minY + 4
        return (bounds.minY + firstTextY) / 2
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
        let header = R(x: 0, y: 0, width: bounds.width, height: contentArea.minY)
        let inside = header.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways]
        if inside { options.insert(.assumeInside) }
        let area = NSTrackingArea(rect: header, options: options, owner: self, userInfo: nil)
        headerTracking = area
        addTrackingArea(area)
        showWindowButtons(inside)
    }

    override func mouseEntered(with event: NSEvent) {
        if let headerTracking, event.trackingArea === headerTracking {
            showWindowButtons(true)
        } else {
            super.mouseEntered(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let headerTracking, event.trackingArea === headerTracking {
            showWindowButtons(false)
        } else {
            super.mouseExited(with: event)
        }
    }

    private func showWindowButtons(_ visible: Bool) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window?.standardWindowButton(type)?.alphaValue = visible ? 1 : 0
        }
    }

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
            profile != crtProfile
        else { return }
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
            if key == "commandAssist" {
                console.sessions.forEach { $0.assist.dismiss() }
            } else {
                console.applyAppearance()
            }
        }
        updateChecks()
    }
    private let tabPitch: CGFloat = 24
    private var hits: [(rect: R, index: Int, tip: ToolTipTag)] = []
    private var indicators: [CALayer] = []

    func refresh() {
        sessions.forEach { $0.poll(force: false) }
        guard window?.occlusionState.contains(.visible) == true || testing else { return }
        browser?.sync()
        connections?.refresh()
        if crtProfile == .classic { overlay?.updateDrift() }
    }

    func invalidateHeader() {
        setNeedsDisplay(R(x: 0, y: 0, width: bounds.width, height: contentArea.minY))
    }

    weak var picker: Picker?
    var connections: ConnectionPanel?
    var browser: FileBrowser?
    var returnPreview: (NSView & TranscriptPane)?
    var previewView: (NSView & WorkspacePreview)?
    var filePreview: FilePreview? { previewView as? FilePreview }
    weak var coveredRoot: NSView?
    var previewPositions = [URL: NSPoint]()
    var browserWidth: CGFloat = 225
    private var contentArea: R {
        let padding: CGFloat = bounds.height < 500 ? 10 : 17
        return R(
            x: 28, y: headerHeight + padding, width: bounds.width - 56,
            height: bounds.height - headerHeight - 2 * padding)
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
        var sidebar = contentArea
        sidebar.size.width = shellFrame.minX - sidebar.minX - 15
        browser?.frame = sidebar
        connections?.frame = R(
            x: contentArea.maxX - panelWidth, y: contentArea.minY,
            width: panelWidth, height: contentArea.height)
        previewView?.frame = shellFrame
        if !tabs.isEmpty, tab.root.frame != shellFrame { tab.root.frame = shellFrame }
        picker?.position()
    }
    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        if let hit = hits.first(where: { $0.tip == tag }), tabs.indices.contains(hit.index) {
            let session = tabs[hit.index]
            let pane = session.active
            let name = pane.remote ? pane.name : session.title ?? pane.name
            return pane.running ? name : name + " · Exited"
        }
        return ""
    }

    private func drawTabs(centerY: CGFloat) {
        // Leave room for the macOS window buttons when revealed.
        let start: CGFloat = 84
        let end = bounds.width - start
        let capacity = max(1, Int((end - start) / tabPitch))
        let count = tabs.count > 1 ? min(tabs.count, capacity) : 0
        let first = min(max(selected - count / 2, 0), tabs.count - count)
        let width = tabPitch * CGFloat(count)
        let left = max(start, min(bounds.midX - width / 2, end - width))
        let firstRect = R(x: left, y: centerY - headerHeight / 2, width: tabPitch, height: headerHeight)
        if hits.count != count || (count > 0 && (hits.first?.rect != firstRect || hits.first?.index != first)) {
            for hit in hits { removeToolTip(hit.tip) }
            hits = (0..<count).map { slot in
                let rect = firstRect.offsetBy(dx: CGFloat(slot) * tabPitch, dy: 0)
                return (rect, first + slot, addToolTip(rect, owner: self, userData: nil))
            }
        }
        while indicators.count > count { indicators.removeLast().removeFromSuperlayer() }
        if count == 0 { return }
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
        pulse.animations = [
            wave("transform.scale", 1, 1.5), wave("shadowRadius", 1.5, 5),
            wave("shadowOpacity", 0.35, 1),
        ]
        pulse.duration = 2.2
        pulse.repeatCount = .infinity
        return pulse
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = hits.first(where: { $0.rect.contains(point) }), tabs.indices.contains(hit.index) {
            if hit.index != selected { select(hit.index) }
            if event.clickCount == 2 { renameTab() } else { draggingTab = tab }
        } else if point.y < contentArea.minY {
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
        let centerY = sessionCenterY
        drawTabs(centerY: centerY)
        guard !tabs.isEmpty else { return }
        // Keep the remote safety cue for a lone SSH session and the restart hint on exit.
        if !shell.running || (tabs.count == 1 && shell.remote) {
            let message = shell.running ? shell.name : "SHELL EXITED    ⌘ ⌥ N  RESTART"
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingMiddle
            let y = tabs.count == 1 ? centerY - 8 : headerHeight
            (message as NSString).draw(
                in: R(x: 84, y: y, width: max(0, bounds.width - 168), height: 17),
                withAttributes: [
                    .font: displayFont(11), .paragraphStyle: style,
                    .foregroundColor: shell.production ? NSColor.systemRed : inkColor,
                ])
        }
    }
}
