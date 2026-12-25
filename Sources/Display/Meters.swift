import AppKit

struct MeterLevel {
    private var start = 0.0
    private var changed = 0.0
    private var peak = 0.0
    private var release = 0.0
    private(set) var value: Double?

    mutating func sample(_ next: Double?, at time: Double, motion: Bool) {
        guard let next else { self = MeterLevel(); return }
        guard let old = value, motion else {
            value = next
            start = next
            peak = next
            release = time
            return
        }
        let held = peakLevel(at: time)
        if old > next && old >= held {
            peak = old
            release = time + 0.68
        } else if next >= held {
            peak = next
            release = time
        }
        if old != next {
            start = level(at: time)
            changed = time
            value = next
        }
    }

    func level(at time: Double) -> Double {
        let t = max(0, min(1, (time - changed) / 0.36))
        return start + ((value ?? 0) - start) * t * t * (3 - 2 * t)
    }

    func peakLevel(at time: Double) -> Double {
        max(value ?? 0, peak - max(0, time - release) * 1.4)
    }

    func animating(at time: Double) -> Bool {
        guard let value else { return false }
        return (start != value && time < changed + 0.36) || peakLevel(at: time) > value
    }
}

// Both the meters and Command Assist align their last row to the pane bottom.
enum FooterGrid {
    static let bottomInset: CGFloat = 3
    static let pitch: CGFloat = 21
    static let lastCenter: CGFloat = 13
}

final class LocalMeters: NSView {
    static let height: CGFloat = 66 + FooterGrid.bottomInset
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    private var levels = Array(repeating: MeterLevel(), count: 3)
    private var timer: Timer?

    func update(_ stats: SystemStats) {
        let now = CACurrentMediaTime()
        let motion =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !UserDefaults.standard.bool(forKey: "reading")
        for (i, sample) in [stats.cpu, stats.ram, stats.diskFree].enumerated() {
            levels[i].sample(sample, at: now, motion: motion)
        }
        needsDisplay = true
        guard timer == nil, levels.contains(where: { $0.animating(at: now) }) else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.needsDisplay = true
            let time = CACurrentMediaTime()
            if self.isHiddenOrHasHiddenAncestor || self.window?.occlusionState.contains(.visible) != true
                || !self.levels.contains(where: { $0.animating(at: time) })
            {
                timer.invalidate()
                self.timer = nil
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = SidebarStyle.font
        let start: CGFloat = 41
        let barWidth = bounds.width - start - 36
        guard barWidth >= 20 else { return }
        let count = max(5, Int(barWidth / 6))
        let pitch = (barWidth - CGFloat((count - 1) / 5)) / CGFloat(count)
        let scale = window?.backingScaleFactor ?? 2
        let now = CACurrentMediaTime()
        for (i, name) in ["CPU", "RAM", "DISK"].enumerated() {
            let center =
                bounds.height - FooterGrid.bottomInset - FooterGrid.lastCenter - CGFloat(2 - i) * FooterGrid.pitch
            let level = levels[i]
            let fraction = level.level(at: now)
            let percent = level.value == nil ? "--" : String(format: "%.0f%%", fraction * 100)
            let label = name as NSString
            let value = percent as NSString
            let size = value.size(withAttributes: [.font: font])
            let top = round(center - size.height / 2)
            label.draw(
                at: P(x: 0, y: top),
                withAttributes: [
                    .font: font, .foregroundColor: inkColor.withAlphaComponent(0.82),
                ])
            value.draw(
                at: P(x: bounds.width - size.width, y: top),
                withAttributes: [
                    .font: font, .foregroundColor: inkColor.withAlphaComponent(0.9),
                ])
            let peak = Int(ceil(level.peakLevel(at: now) * Double(count))) - 1
            for j in 0..<count {
                let lit = min(1, max(0, fraction * Double(count) - Double(j)))
                let held =
                    j == peak && level.peakLevel(at: now) > (level.value ?? 0) && Double(j) >= fraction * Double(count)
                let left = (CGFloat(j) * pitch * scale).rounded() / scale
                let right = (CGFloat(j + 1) * pitch * scale).rounded() / scale
                inkColor.withAlphaComponent(held ? 0.98 : 0.055 + 0.59 * lit).setFill()
                R(
                    x: start + left + CGFloat(j / 5), y: center - 4,
                    width: right - left - 1.5, height: 8
                ).fill()
            }
        }
    }
}
