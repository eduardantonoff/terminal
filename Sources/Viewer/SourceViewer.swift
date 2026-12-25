import AppKit
import SwiftTerm

final class SourceViewer: FilePreview {
    let text = SourceText()
    private let heading = NSTextField(labelWithString: "")
    override var focusTarget: NSView { text }
    private(set) var loaded = false
    private var measured = NSSize.zero
    private(set) var searchBar: FindBar?
    private var loading: BlockOperation?
    private var searchTask: BlockOperation?
    private var matches = [NSRange]()
    private var current = 0

    init(frame: NSRect, entry: BrowserEntry, repository: URL?, position: NSPoint?, match: ProjectMatch? = nil) {
        super.init(frame: frame, file: entry.url)
        hasHorizontalScroller = true
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.isHorizontallyResizable = true
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: 10_000_000, height: 100_000_000)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = text.maxSize
        text.selectedTextAttributes = [.backgroundColor: inkColor.withAlphaComponent(0.23)]
        text.setAccessibilityLabel(file.lastPathComponent)
        documentView = text
        heading.font = displayFont(12)
        heading.textColor = inkColor.withAlphaComponent(0.83)
        heading.backgroundColor = surface(0.055)
        heading.drawsBackground = true
        heading.lineBreakMode = .byTruncatingTail
        heading.isHidden = true
        addSubview(heading)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateHeading),
            name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(selectionChanged),
            name: NSTextView.didChangeSelectionNotification, object: text)
        let task = BlockOperation()
        loading = task
        task.addExecutionBlock { [weak self, weak task] in
            guard task?.isCancelled == false else { return }
            let content = SourceContent(entry: entry, repository: repository) { plain in
                guard task?.isCancelled == false else { return false }
                DispatchQueue.main.async { [weak self] in
                    self?.show(plain, at: position, match: match)
                }
                return true
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if !self.loaded { self.show(content, at: position, match: match) }
                self.applySyntax(content)
                self.loading = nil
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { task.start() }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { loading?.cancel(); searchTask?.cancel() }

    private func applySyntax(_ content: SourceContent) {
        guard let storage = text.textStorage else { return }
        text.index = content.index
        storage.beginEditing()
        for span in content.spans {
            storage.addAttribute(.foregroundColor, value: span.tone.color, range: span.range)
        }
        storage.endEditing()
        if text.selectedRange().length > 0 { text.updateEmphasis() }
        text.needsDisplay = true
        updateHeading()
    }

    private func show(_ content: SourceContent, at position: NSPoint?, match: ProjectMatch?) {
        guard let storage = text.textStorage, let manager = text.layoutManager,
            let container = text.textContainer
        else { return }
        let font = displayFont(14)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.tabStops = []
        style.defaultTabInterval = ("    " as NSString).size(withAttributes: [.font: font]).width
        let body = NSAttributedString(
            string: content.string,
            attributes: [
                .font: font, .foregroundColor: inkColor, .paragraphStyle: style, .ligature: 0,
            ])
        storage.setAttributedString(body)
        if !content.lines.isEmpty {
            let ruler = LineNumbers(viewer: self, lines: content.lines)
            verticalRulerView = ruler
            hasVerticalRuler = true
            rulersVisible = true
        }
        if content.lines.count > 1000 {
            // Limit initial layout to the viewport.
            // Reserve the full height using the unwrapped editor's line pitch.
            manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: 1))
            let pitch = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height
            text.minSize.height = pitch * CGFloat(content.lines.count) + 20
            let viewport = NSRect(origin: position ?? .zero, size: contentSize)
            manager.ensureLayout(forBoundingRect: viewport, in: container)
        } else {
            manager.ensureLayout(for: container)
        }
        updateExtent()
        layoutSubtreeIfNeeded()
        sizeDocument()
        // AppKit reserves the overlay ruler as a negative scroll origin.
        let left = rulersVisible ? -(verticalRulerView?.ruleThickness ?? 0) : 0
        text.scroll(position ?? NSPoint(x: left, y: 0))
        loaded = true
        if let match, NSMaxRange(match.range) <= content.string.utf16.count {
            text.setSelectedRange(match.range)
            text.scrollRangeToVisible(match.range)
        }
        updateHeading()
        if let searchBar { findBarSearchTextChanged(searchBar) }
    }

    override func layout() {
        super.layout()
        sizeDocument()
        positionSearch()
        updateHeading()
    }

    @objc private func selectionChanged() {
        if loaded { text.updateEmphasis(); updateHeading() }
    }

    @objc private func updateHeading() {
        guard loaded, let manager = text.layoutManager, let container = text.textContainer,
            contentView.bounds.minY > 20
        else { heading.isHidden = true; return }
        if text.minSize.height > 0 {
            updateExtent()
            sizeDocument()
        }
        let point = NSPoint(x: 0, y: contentView.bounds.minY - text.textContainerOrigin.y + 1)
        let glyph = manager.glyphIndex(for: point, in: container)
        guard glyph < manager.numberOfGlyphs else { heading.isHidden = true; return }
        let start = manager.characterIndexForGlyph(at: glyph)
        guard let title = text.index.headings[start] else { heading.isHidden = true; return }
        let x = (verticalRulerView?.ruleThickness ?? 0) + 10
        heading.stringValue = " " + title
        heading.frame = R(
            x: x, y: 0, width: min(max(0, bounds.width - x), heading.intrinsicContentSize.width + 8), height: 20)
        heading.isHidden = searchBar != nil || text.selectedRange().location == start
    }

    private func positionSearch() {
        guard let bar = searchBar else { return }
        let size = bar.intrinsicContentSize
        let bottom =
            isFlipped ? bounds.maxY - size.height - FooterGrid.bottomInset : bounds.minY + FooterGrid.bottomInset
        var frame = R(x: bounds.midX - size.width / 2, y: bottom, width: size.width, height: size.height)
        if !matches.isEmpty, let manager = text.layoutManager, let container = text.textContainer {
            let glyphs = manager.glyphRange(forCharacterRange: matches[current], actualCharacterRange: nil)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
            let hit = convert(rect, from: text)
            if frame.intersects(hit) {
                frame.origin.y = isFlipped ? hit.minY - size.height - 6 : hit.maxY + 6
            }
        }
        if bar.frame != frame { bar.frame = frame }
    }

    private func updateExtent() {
        guard let manager = text.layoutManager, let container = text.textContainer else { return }
        let used = manager.usedRect(for: container)
        measured = NSSize(
            width: ceil(used.maxX + text.textContainerOrigin.x) + 14,
            height: max(text.minSize.height, ceil(used.maxY) + 24))
    }

    private func sizeDocument() {
        let size = NSSize(
            width: max(contentSize.width, measured.width), height: max(contentSize.height, measured.height))
        if text.frame.size != size { text.setFrameSize(size) }
    }
}

private final class LineNumbers: NSRulerView {
    private let lines: [Int: Int]
    private let font = displayFont(11)
    override var isFlipped: Bool { true }

    init(viewer: SourceViewer, lines: [Int: Int]) {
        self.lines = lines
        super.init(scrollView: viewer, orientation: .verticalRuler)
        clipsToBounds = true
        clientView = viewer.text
        ruleThickness = 16 + CGFloat(max(2, String(lines.count).count)) * 7
    }
    required init(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        screenColor.setFill()
        bounds.fill()
        guard let text = clientView as? NSTextView, let manager = text.layoutManager,
            let container = text.textContainer
        else { return }
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let range = manager.glyphRange(forBoundingRect: visible, in: container)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: inkColor.withAlphaComponent(0.39),
        ]
        manager.enumerateLineFragments(forGlyphRange: range) { rect, _, _, glyphs, _ in
            guard let number = self.lines[manager.characterIndexForGlyph(at: glyphs.location)] else { return }
            let label = String(number) as NSString
            let y = self.convert(NSPoint(x: 0, y: rect.minY + origin.y), from: text).y
            let x = self.bounds.width - label.size(withAttributes: attributes).width - 3
            label.draw(at: NSPoint(x: x, y: y + 2), withAttributes: attributes)
        }
    }
}

extension SourceViewer: TerminalFindBarDelegate {
    func find(_ sender: NSMenuItem) {
        if let bar = searchBar {
            switch sender.tag {
            case Int(NSFindPanelAction.next.rawValue): findBar(bar, findNext: true)
            case Int(NSFindPanelAction.previous.rawValue): findBar(bar, findNext: false)
            default: bar.focusSearchField()
            }
            return
        }
        let bar = FindBar(label: "Find in file")
        heading.isHidden = true
        searchBar = bar
        bar.findBarDelegate = self
        addSubview(bar)
        positionSearch()
        bar.focusSearchField()
    }

    func findBarClose(_ bar: TerminalFindBar) {
        clearMatches()
        searchBar?.removeFromSuperview()
        searchBar = nil
        updateHeading()
        window?.makeFirstResponder(text)
    }

    private func clearMatches() {
        searchTask?.cancel()
        searchTask = nil
        if !matches.isEmpty { highlight(matches[current], active: false) }
        matches.removeAll()
        current = 0
    }

    func findBarOptionsChanged(_ bar: TerminalFindBar) { findBarSearchTextChanged(bar) }

    func findBarSearchTextChanged(_ bar: TerminalFindBar) {
        clearMatches()
        guard !bar.searchText.isEmpty else { bar.setFindStatus(.none); return }
        let options = bar.options
        var pattern = options.regex ? bar.searchText : NSRegularExpression.escapedPattern(for: bar.searchText)
        if options.wholeWord { pattern = "(?<!\\w)(?:" + pattern + ")(?!\\w)" }
        let expression: NSRegularExpression
        do {
            expression = try NSRegularExpression(
                pattern: pattern, options: options.caseSensitive ? [] : .caseInsensitive)
        } catch {
            bar.setFindStatus(.message(error.localizedDescription))
            return
        }
        bar.setFindStatus(.found)
        let source = text.string
        let task = BlockOperation()
        task.addExecutionBlock { [weak task, weak self, weak bar] in
            var ranges = [NSRange]()
            expression.enumerateMatches(
                in: source, options: .reportProgress, range: NSRange(location: 0, length: source.utf16.count)
            ) {
                match, _, stop in
                guard task?.isCancelled == false else { stop.pointee = true; return }
                if let range = match?.range, range.length > 0 { ranges.append(range) }
            }
            let result = ranges
            DispatchQueue.main.async { [weak self, weak bar, weak task] in
                guard let self, let bar, let task, self.searchBar === bar, self.searchTask === task else { return }
                self.matches = result
                if result.isEmpty { bar.setFindStatus(.notFound) } else { self.revealMatch(bar) }
            }
        }
        searchTask = task
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) { task.start() }
    }

    func findBar(_ bar: TerminalFindBar, findNext forward: Bool) {
        guard !matches.isEmpty else { return }
        highlight(matches[current], active: false)
        current = (current + (forward ? 1 : -1) + matches.count) % matches.count
        revealMatch(bar)
    }

    private func highlight(_ range: NSRange, active: Bool) {
        if active {
            text.layoutManager?.addTemporaryAttributes(
                [.backgroundColor: inkColor, .foregroundColor: screenColor],
                forCharacterRange: range)
        } else {
            text.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
            text.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        }
    }

    private func revealMatch(_ bar: TerminalFindBar) {
        let match = matches[current]
        highlight(match, active: true)
        text.scrollRangeToVisible(match)
        positionSearch()
        bar.setFindStatus(.matches(current: current + 1, total: matches.count, capped: false))
    }
}
