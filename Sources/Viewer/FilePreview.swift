import AppKit
import SwiftTerm

@MainActor protocol WorkspacePreview: AnyObject {
    var focusTarget: NSView { get }
    func willClose()
}

class FilePreview: NSScrollView, WorkspacePreview {
    let file: URL
    func willClose() {}
    var focusTarget: NSView { self }
    override var acceptsFirstResponder: Bool { true }

    init(frame: NSRect, file: URL) {
        self.file = file
        super.init(frame: frame)
        drawsBackground = false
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
        presentPreview(preview)
    }

    func presentPreview(_ preview: NSView & WorkspacePreview, fade: Bool = true) {
        // Keep the live PTY laid out under either kind of preview.
        coveredRoot = tab.root
        tab.root.alphaValue = 0
        preview.frame = shellFrame
        previewView = preview
        addSubview(preview)
        if fade { preview.phosphorFade() }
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
        previewView.willClose()
        coveredRoot?.alphaValue = 1
        coveredRoot = nil
        previewView.removeFromSuperview()
        self.previewView = nil
        if focus && !tabs.isEmpty { shell.focus() }
    }
}
