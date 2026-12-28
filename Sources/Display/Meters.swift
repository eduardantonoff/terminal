import AppKit

// Both the meters and Command Assist align their last row to the pane bottom.
enum FooterGrid {
    static let bottomInset: CGFloat = 3
    static let pitch: CGFloat = 21
    static let lastCenter: CGFloat = 13
}

final class LocalMeters: NSView {
    static let height: CGFloat = 60 + FooterGrid.bottomInset
    override var isFlipped: Bool { true }
    private var stats = SystemStats()
    private let trace = CAShapeLayer()
    private let area = CAShapeLayer()
    private let tip = CALayer()
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var ramText: String { stats.ramUsedBytes.map { String(format: "%.1f", Double($0) / 1_073_741_824) } ?? "—" }
    private var diskText: String {
        guard let bytes = stats.diskFreeBytes else { return "—" }
        let gb = Double(bytes) / 1_000_000_000
        return String(format: gb < 10 ? "%.1f" : "%.0f", gb)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        area.fillColor = inkColor.withAlphaComponent(0.09).cgColor
        trace.fillColor = nil
        trace.strokeColor = brightInk.withAlphaComponent(0.93).cgColor
        trace.lineWidth = 1.1
        trace.lineJoin = .round
        tip.bounds = R(x: 0, y: 0, width: 4, height: 4)
        tip.cornerRadius = 2
        tip.backgroundColor = brightInk.cgColor
        tip.isHidden = true
        for part in [area, trace, tip] { layer?.addSublayer(part) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(_ stats: SystemStats) {
        let previous = self.stats.history
        self.stats = stats
        if previous.samples.last?.time != stats.history.samples.last?.time {
            updateTrace(from: previous)
        }
        setAccessibilityValue("RAM \(ramText) GB used, disk \(diskText) GB free")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 10 else { return }
        drawReadings(pixel: 1 / (window?.backingScaleFactor ?? 2))
    }

    override func layout() {
        super.layout()
        if trace.frame != bounds { updateTrace(from: nil) }
    }

    private func updateTrace(from previous: CPUHistory?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for part in [area, trace, tip] { part.removeAnimation(forKey: "sample") }
        area.frame = bounds
        trace.frame = bounds
        let graph = R(x: 0, y: 0, width: bounds.width, height: 36).insetBy(dx: 2, dy: 2)
        let samples = stats.history.samples
        guard graph.width > 0, let last = samples.last else {
            area.path = nil
            trace.path = nil
            tip.isHidden = true
            return
        }

        func point(_ time: TimeInterval, _ usage: Double, ending: TimeInterval) -> P {
            let age = (ending - time) / CPUHistory.duration
            return convertToLayer(P(x: graph.maxX - graph.width * age, y: graph.maxY - graph.height * usage))
        }
        let points = samples.map { point($0.time, $0.usage, ending: last.time) }
        let target = Self.paths(points, baseline: convertToLayer(P(x: 0, y: graph.maxY)).y)
        trace.path = target.line
        area.path = target.fill
        tip.isHidden = false
        tip.position = points.last!

        guard let old = previous?.samples.last, last.time > old.time,
            last.time - old.time <= CPUHistory.maxInterval, samples.count > 1,
            !isHiddenOrHasHiddenAncestor, window?.occlusionState.contains(.visible) == true,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            !UserDefaults.standard.bool(forKey: "reading")
        else { return }

        // Match vertices by sample time. New points grow from the old tip so the
        // right edge stays anchored even when the oldest point expires.
        let start = point(old.time, old.usage, ending: old.time)
        let origin = samples.map { $0.time > old.time ? start : point($0.time, $0.usage, ending: old.time) }
        let source = Self.paths(origin, baseline: convertToLayer(P(x: 0, y: graph.maxY)).y)
        func animate(_ part: CALayer, _ key: String, from value: Any) {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = value
            animation.duration = 0.82
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            part.add(animation, forKey: "sample")
        }
        animate(trace, "path", from: source.line)
        animate(area, "path", from: source.fill)
        animate(tip, "position", from: NSValue(point: start))
    }

    private static func paths(_ points: [P], baseline: CGFloat) -> (line: CGPath, fill: CGPath) {
        let line = CGMutablePath()
        line.addLines(between: points)
        let fill = CGMutablePath()
        fill.addPath(line)
        fill.addLine(to: P(x: points.last!.x, y: baseline))
        fill.addLine(to: P(x: points.first!.x, y: baseline))
        fill.closeSubpath()
        return (line, fill)
    }

    private func drawReadings(pixel: CGFloat) {
        func part(_ text: String, _ color: NSColor, _ font: NSFont = SidebarStyle.nameFont) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        }
        let muted = inkColor.withAlphaComponent(0.85)
        let hairline = brightInk.withAlphaComponent(0.20)
        let center = bounds.height - FooterGrid.bottomInset - FooterGrid.lastCenter
        let text = NSMutableAttributedString()
        text.append(part("RAM ", muted))
        text.append(part(ramText, brightInk))
        text.append(part(" GB", muted, SidebarStyle.font))
        text.append(part(bounds.width < 230 ? " · " : "  ·  ", muted))
        text.append(part("DISK ", muted))
        text.append(part(diskText, brightInk))
        text.append(part(" GB free", muted, SidebarStyle.font))
        let size = text.size()
        let left = round((bounds.width - size.width) / 2)
        let rule = max(0, left - min(10, floor(left / 2)))
        hairline.setFill()
        R(x: 0, y: center, width: rule, height: pixel).fill()
        R(x: bounds.width - rule, y: center, width: rule, height: pixel).fill()
        text.draw(at: P(x: left, y: round(center - size.height / 2)))
    }
}
