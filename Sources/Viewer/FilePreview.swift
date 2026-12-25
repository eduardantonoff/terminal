import AppKit
import SwiftTerm

class FilePreview: NSScrollView {
    let file: URL
    weak var coveredRoot: NSView?
    var focusTarget: NSView { self }
    override var acceptsFirstResponder: Bool { true }

    init(frame: NSRect, file: URL) {
        self.file = file
        super.init(frame: frame)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension Console {
    func showFile(_ entry: BrowserEntry, repository: URL?, forceDiff: Bool = false, match: ProjectMatch? = nil) {
        if match == nil { picker?.dismiss(restore: false) }
        closePreview(focus: false)
        let preview: FilePreview
        if let repository, forceDiff || entry.status == "M" {
            preview = DiffViewer(frame: shellFrame, repository: repository, entry: entry)
        } else {
            preview = SourceViewer(
                frame: shellFrame, entry: entry, repository: repository,
                position: previewPositions[entry.url], match: match)
        }
        // Keep the live PTY laid out, but never show its text behind a document.
        preview.coveredRoot = tab.root
        tab.root.alphaValue = 0
        previewView = preview
        addSubview(preview)
        preview.phosphorFade()
        window?.makeFirstResponder(preview.focusTarget)
    }

    func closePreview(focus: Bool = true) {
        guard let previewView else { return }
        if let source = previewView as? SourceViewer, source.loaded {
            if previewPositions.count >= 100, let key = previewPositions.keys.first {
                previewPositions.removeValue(forKey: key)
            }
            previewPositions[source.file] = source.contentView.bounds.origin
        }
        previewView.coveredRoot?.alphaValue = 1
        previewView.removeFromSuperview()
        self.previewView = nil
        if focus && !tabs.isEmpty { shell.focus() }
    }
}
