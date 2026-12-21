import AppKit

typealias P = CGPoint
typealias R = CGRect

final class Console: NSView, NSViewToolTipOwner {
    override var isFlipped: Bool { true }
    private(set) var stats = SystemStats()
    var tabs: [SessionTab] = []
    var selected = 0
    var closedTabs: [(PaneLayout, Int, String?)] = []
    private var draggingTab: SessionTab?
    var fontSize = preferredFontSize
    weak var overlay: Glass?
    var preferences: [String] {
        ["reading", profileKey("softGlow"), "notify", "phosphorVariation"]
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
            console.applyAppearance()
        }
        updateChecks()
    }
    private var hits: [(R, Int)] = []

    func refresh() {
        runner.updateMotion()
        sessions.forEach { $0.poll() }
        guard window?.occlusionState.contains(.visible) == true || testing else { return }
        browser?.sync()
        overlay?.updateDrift()
        stats.sample()
        setNeedsDisplay(R(x: 0, y: 0, width: bounds.width, height: 74))
        setNeedsDisplay(R(x: 0, y: bounds.height - 57, width: bounds.width, height: 57))
    }

    let runner = Runner(frame: R(x: 0, y: 0, width: 20, height: 20))
    var browser: FileBrowser?
    var browserWidth: CGFloat = 256
    private var contentArea: R {
        let padding: CGFloat = bounds.height < 500 ? 10 : 17
        return R(x: 28, y: 69 + padding, width: bounds.width - 56, height: bounds.height - 125 - 2 * padding)
    }
    var shellFrame: R {
        var area = contentArea
        if browser != nil {
            let offset = min(browserWidth, floor(area.width * 0.45)) + 15
            area.origin.x += offset
            area.size.width -= offset
        }
        return area
    }
    override func layout() {
        super.layout()
        runner.isHidden = bounds.width < 740
        runner.setFrameOrigin(P(x: bounds.width - 141, y: 34))
        runner.updateMotion()
        var sidebar = contentArea
        sidebar.size.width = shellFrame.minX - sidebar.minX - 15
        browser?.frame = sidebar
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
    func fill(_ r: R, _ a: Double) {
        c.setFillColor(inkColor.withAlphaComponent(a).cgColor)
        c.fill(r)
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
        guard !tabs.isEmpty, !shell.remote else { return "" }
        return shell.git?.tooltip ?? ""
    }

    private var branchGap: CGFloat { bounds.width < 740 ? 14 : 22 }
    private var minimumTabWidth: CGFloat { bounds.width < 740 ? 78 : 90 }

    private func drawBranch(at x: CGFloat, available: CGFloat) -> CGFloat {
        guard !shell.remote, let git = shell.git, available >= 60 else {
            branchFrame = .zero
            return x
        }
        let font = displayFont(14)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let label = git.branch as NSString
        let primary = git.primary as NSString
        let primaryWidth = ceil(primary.size(withAttributes: [.font: font]).width)
        let (summary, summaryWidth) = git.summary(fitting: available - 94, font: font)
        let branchWidth = available - summaryWidth
        let showPrimary = primary.length > 0 && branchWidth >= primaryWidth + 160
        let color = inkColor.withAlphaComponent(0.90)
        ("\u{efa0}" as NSString).draw(at: P(x: x, y: 35), withAttributes: [
            .font: NSFont(name: "PromptLucide", size: 16) ?? font, .foregroundColor: color,
        ])
        var cursor = x + 23
        if showPrimary {
            text(git.primary, cursor, 35, 14, 0.64)
            cursor += primaryWidth + 9
            text("/", cursor, 35, 14, 0.42)
            cursor += 19
            let box = R(x: cursor, y: 39, width: 10, height: 10)
            inkColor.setStroke()
            NSBezierPath(roundedRect: box, xRadius: 1, yRadius: 1).stroke()
            inkColor.setFill()
            NSBezierPath(ovalIn: box.insetBy(dx: 3.5, dy: 3.5)).fill()
            cursor += 17
        }
        let width = min(x + branchWidth - cursor, ceil(label.size(withAttributes: [.font: font]).width) + 2)
        branchFrame = R(x: x, y: 30, width: cursor + width + summaryWidth - x, height: 30)
        label.draw(in: R(x: cursor, y: 35, width: width, height: 22), withAttributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: style,
        ])
        if !summary.isEmpty {
            let iconX = cursor + width + 18
            ("\u{efa1}" as NSString).draw(at: P(x: iconX, y: 35), withAttributes: [
                .font: NSFont(name: "PromptLucide", size: 16) ?? font, .foregroundColor: color,
            ])
            text(summary, iconX + 22, 35, 14, 0.86)
        }
        return branchFrame.maxX + branchGap
    }

    private func drawTabs(start: CGFloat, end: CGFloat) {
        hits.removeAll()
        if tabs.count == 1 {
            if shell.remote {
                let label = String(shell.name.prefix(max(8, Int((end - start) / 9))))
                text(
                    label, bounds.midX - CGFloat(label.count) * 4.5, 35, 15, 1, bold: true,
                    color: shell.production ? .systemRed : brightInk)
            }
            return
        }
        let capacity = max(1, Int((end - start - 30) / minimumTabWidth))
        let count = min(tabs.count, capacity)
        let first = min(max(selected - count / 2, 0), tabs.count - count)
        let width = min(166, (end - start - 30) / CGFloat(count))
        let stripWidth = width * CGFloat(count) + 30
        let left = max(start, min(bounds.midX - stripWidth / 2, end - stripWidth))
        for i in first..<(first + count) {
            let rect = R(x: left + CGFloat(i - first) * width, y: 29, width: width - 4, height: 30)
            hits.append((rect, i))
            let current = i == selected
            fill(rect, current ? 0.16 : 0.028)
            let pane = tabs[i].active
            let prefix =
                !pane.running ? "×" : tabs[i].root.panes.contains(where: { $0.unread }) ? "•" : String(i + 1)
            let label = prefix + " " + (pane.remote ? pane.name : tabs[i].title ?? pane.name)
            let limit = max(3, Int((rect.width - 14) / 8.5))
            c.saveGState()
            c.clip(to: rect)
            text(
                label.count > limit ? String(label.prefix(limit - 1)) + "…" : label, rect.minX + 7, 35, 14,
                current || pane.production || prefix == "•" ? 1 : 0.64, bold: current, color: pane.production ? .systemRed : inkColor)
            c.restoreGState()
        }
        let x = left + width * CGFloat(count)
        hits.append((R(x: x, y: 29, width: 30, height: 30), -1))
        text("+", x + 9, 32, 18, 0.72)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command), branchFrame.contains(point), !tabs.isEmpty,
            !shell.remote, let git = shell.git {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(git.branch, forType: .string)
            return
        }
        if let hit = hits.first(where: { $0.0.contains(point) }) {
            if hit.1 < 0 {
                newTab()
            } else {
                select(hit.1)
                if event.clickCount == 2 { renameTab() } else { draggingTab = tab }
            }
        } else if point.y < 69 {
            window?.performDrag(with: event)
        }
    }
    override func mouseUp(with event: NSEvent) { draggingTab = nil }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let draggingTab, draggingTab === tab,
            let index = hits.first(where: { $0.0.contains(point) })?.1,
            tabs.indices.contains(index), index != selected
        else { return }
        tabs.remove(at: selected)
        tabs.insert(draggingTab, at: index)
        select(index)
    }
    override func draw(_ dirtyRect: NSRect) {
        screenColor.setFill()
        dirtyRect.fill()
        let compact = bounds.width < 740
        let right = bounds.width - 28
        let bottom = bounds.height - 56
        let now = Date()
        let size: CGFloat = compact ? 14 : 16
        let stamp = clock.string(from: now)
        let stampWidth = (stamp as NSString).size(withAttributes: [.font: displayFont(size)]).width
        let date = localDate.string(from: now).uppercased()
        let dateWidth = (date as NSString).size(withAttributes: [.font: displayFont(size)]).width
        text(date, 28, 35, size, 0.85)
        text(stamp, right - stampWidth, 35, size, 0.85)
        line(28, 69, right, 69, 0.60, 1)
        line(28, bottom, right, bottom, 0.60, 1)

        guard !tabs.isEmpty else { return }
        let end = (compact ? right - stampWidth : runner.frame.minX) - 18
        let branchStart = 28 + dateWidth + (compact ? 16 : 24)
        let reserved: CGFloat = tabs.count > 1 ? 2 * minimumTabWidth + 30 + branchGap : 0
        let afterBranch = drawBranch(at: branchStart, available: min(540, end - branchStart - reserved))
        drawTabs(start: afterBranch, end: end)
        if !shell.running {
            text("SHELL EXITED    ⌘ ⌥ N  RESTART", 28, bottom + 17, 14)
            return
        }
        let gap: CGFloat = compact ? 14 : 36
        let width = (bounds.width - 56 - 2 * gap) / 3
        let meters = [("CPU", stats.cpu), ("RAM", stats.ram), ("DISK FREE", stats.diskFree)]
        for (index, meter) in meters.enumerated() {
            let x = 28 + CGFloat(index) * (width + gap)
            let fontSize: CGFloat = compact ? 12 : 14
            let labelWidth = CGFloat(meter.0.count + 1) * fontSize * 0.61
            let barWidth = width - labelWidth - fontSize * 3
            let steps = max(5, Int(barWidth / 8))
            let value = meter.1.map { String(format: "%3.0f%%", $0 * 100) } ?? "  --"
            text(meter.0, x, bottom + 17, fontSize, 0.87, bold: true)
            text(value, x + width - fontSize * 2.45, bottom + 17, fontSize, 1, bold: true, color: brightInk)
            // Separate banks of five like a segmented level meter.
            let bankGap: CGFloat = compact ? 1 : 2
            let step = (barWidth - CGFloat((steps - 1) / 5) * bankGap) / CGFloat(steps)
            for i in 0..<steps {
                let offset = CGFloat(i) * step + CGFloat(i / 5) * bankGap
                let lit = min(1, max(0, (meter.1 ?? 0) * Double(steps) - Double(i)))
                fill(
                    R(x: x + labelWidth + offset, y: bottom + 20, width: step - 2, height: 12),
                    0.085 + 0.66 * lit)
            }
        }
    }
}
