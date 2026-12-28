import AppKit

final class BrowserCell: NSTableCellView {
    private let stats = NSTextField(labelWithString: "")
    private var expanded = false

    init(node: BrowserEntry, height: CGFloat, expanded: Bool) {
        let url = node.url
        super.init(frame: R(x: 0, y: 0, width: 200, height: height))
        let image = NSImageView(
            image: Self.icon(
                node.folder ? (expanded ? "folder-open" : "folder") : Self.symbol(url)))
        image.frame = R(x: 1, y: (height - 13) / 2, width: 13, height: 13)
        image.contentTintColor = node.folder ? inkColor : brightInk.withAlphaComponent(0.86)
        let label = NSTextField(labelWithString: url.lastPathComponent)
        label.font = SidebarStyle.font
        label.textColor = node.folder ? SidebarStyle.nameColor : inkColor.withAlphaComponent(node.deleted ? 0.45 : 1)
        label.lineBreakMode = .byTruncatingMiddle
        if !node.folder, !url.pathExtension.isEmpty {
            let name = NSMutableAttributedString(attributedString: label.attributedStringValue)
            let length = url.pathExtension.utf16.count + 1
            if name.length > length {
                name.addAttribute(
                    .foregroundColor, value: inkColor.withAlphaComponent(node.deleted ? 0.34 : 0.64),
                    range: NSRange(location: name.length - length, length: length))
                label.attributedStringValue = name
            }
        }
        if node.ignored {
            label.alphaValue = 0.51
            image.alphaValue = 0.51
        }
        addSubview(image)
        addSubview(label)
        imageView = image
        textField = label
        self.expanded = expanded
        configure(node.change)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setExpanded(_ open: Bool) {
        expanded = open
        imageView?.image = Self.icon(open ? "folder-open" : "folder")
        needsLayout = true
    }

    private static var icons = [String: NSImage]()
    private static func icon(_ name: String) -> NSImage {
        if let cached = icons[name] { return cached }
        let image =
            Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "BrowserIcons")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage(
                systemSymbolName: name.hasPrefix("folder") ? "folder" : "doc", accessibilityDescription: nil)!
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        icons[name] = image
        return image
    }
    private static let types = [
        "py": "python", "ts": "typescript", "js": "javascript", "mjs": "javascript", "jsx": "react",
        "tsx": "react",
        "sh": "shell", "zsh": "shell", "bash": "shell", "rs": "rust", "md": "markdown", "rb": "ruby",
        "kt": "kotlin",
        "h": "c", "hpp": "cpp", "scss": "sass", "yml": "file-text", "yaml": "file-text", "txt": "file-text",
        "jpg": "file-image", "jpeg": "file-image", "png": "file-image", "svg": "file-image",
        "gif": "file-image",
        "zip": "file-archive", "gz": "file-archive", "tar": "file-archive", "pdf": "file-text",
    ]
    private static func symbol(_ url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if name.hasPrefix("dockerfile") { return "docker" }
        if name.hasPrefix(".git") { return "git" }
        if let icon = Self.types[ext] { return icon }
        return ["swift", "lua", "java", "c", "cpp", "go", "vue", "html", "css", "sass", "xml", "json", "php"]
            .contains(ext) ? ext : "file"
    }

    private func configure(_ change: Change) {
        guard !change.status.isEmpty else { return }
        let text = NSMutableAttributedString()
        func append(_ value: String, alpha: CGFloat) {
            text.append(
                NSAttributedString(
                    string: value,
                    attributes: [
                        .font: SidebarStyle.font, .foregroundColor: inkColor.withAlphaComponent(alpha),
                    ]))
        }
        if change.added > 0 { append("+\(change.added) ", alpha: 0.88) }
        if change.removed > 0 { append("−\(change.removed) ", alpha: 0.7) }
        append(change.status, alpha: 1)
        stats.attributedStringValue = text
        stats.sizeToFit()
        addSubview(stats)
    }

    override func layout() {
        super.layout()
        stats.isHidden = expanded
        let width = expanded || stats.superview == nil ? 0 : stats.frame.width
        stats.setFrameOrigin(P(x: bounds.width - width, y: floor((bounds.height - stats.frame.height) / 2)))
        if let textField {
            let height = textField.intrinsicContentSize.height
            textField.frame = R(
                x: 18, y: floor((bounds.height - height) / 2),
                width: max(0, bounds.width - 20 - width), height: height)
        }
    }
}

final class BrowserRow: NSTableRowView {
    static let indent: CGFloat = 10
    var depth = 0
    var activeGuide: Int? { didSet { if oldValue != activeGuide { needsDisplay = true } } }
    var hover = false { didSet { needsDisplay = true } }
    override func drawBackground(in dirtyRect: NSRect) {
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        for level in 0..<depth {
            brightInk.withAlphaComponent(level == activeGuide ? 0.43 : 0.13).setFill()
            R(x: CGFloat(level) * Self.indent + 8, y: 0, width: pixel, height: bounds.height).fill()
        }
        if hover {
            inkColor.withAlphaComponent(0.07).setFill()
            bounds.fill()
        }
    }
    override func drawSelection(in dirtyRect: NSRect) {
        inkColor.withAlphaComponent(0.17).setFill()
        bounds.fill()
        brightInk.setFill()
        R(x: 0, y: 0, width: 2, height: bounds.height).fill()
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner as? BrowserRow === self }.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
}
