import AppKit

// Persist only layout, directories and explicitly created local tmux session names.
indirect enum PaneLayout: Codable, Equatable {
    case leaf(String)
    case persistent(String, String)
    case pair(Bool, Double, PaneLayout, PaneLayout)

    // Validate decoded state before constructing any windows or starting PTYs.
    var paneCount: Int {
        switch self {
        case .leaf, .persistent: return 1
        case let .pair(_, _, left, right): return left.paneCount + right.paneCount
        }
    }

    func build(in console: Console) -> NSView {
        switch self {
        case .leaf(let directory):
            return Shell(directory: directory, console: console)
        case .persistent(let directory, let name):
            let pane = Shell(directory: directory, console: console)
            if Shell.validSessionName(name) {
                pane.tmuxSession = name
                pane.reattachOnly = true
            }
            return pane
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
        if let shell = self as? Shell, let name = shell.tmuxSession {
            return .persistent(shell.directory, name)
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

    var isRestorable: Bool {
        layouts.indices.contains(selected) && layouts.count == focus.count
            && zip(layouts, focus).allSatisfy { (0..<$0.paneCount).contains($1) }
    }

    static func recover(from store: UserDefaults) -> [Workspace]? {
        for key in ["windows", "previousWindows"] {
            if let data = store.data(forKey: key),
                let saved = try? JSONDecoder().decode([Workspace].self, from: data),
                !saved.isEmpty, saved.allSatisfy(\.isRestorable)
            {
                return saved
            }
        }
        return nil
    }
}
