import AppKit
import SwiftTerm

final class PromptWindow: NSWindow {
    let terminalConsole = Console(frame: R(x: 0, y: 0, width: 1160, height: 740))
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder is PromptTerminal, terminalConsole.previewView != nil { return false }
        if let old = firstResponder as? PromptTerminal, old !== responder { old.owner?.assist.dismiss() }
        return super.makeFirstResponder(responder)
    }
    override func sendEvent(_ event: NSEvent) {
        if let assist = (firstResponder as? PromptTerminal)?.owner?.assist, !assist.isHidden {
            if event.type == .keyDown, assist.handle(event) { return }
            if event.type == .rightMouseDown
                || ((event.type == .leftMouseDown || event.type == .scrollWheel)
                    && !assist.bounds.contains(assist.convert(event.locationInWindow, from: nil)))
            {
                assist.dismiss()
            }
        }
        if let picker = terminalConsole.picker {
            if event.type == .keyDown, event.keyCode == 53 {
                picker.dismiss()
                return
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown,
                !picker.bounds.contains(picker.convert(event.locationInWindow, from: nil))
            {
                picker.dismiss()
            }
        }
        if event.type == .keyDown, let preview = terminalConsole.previewView {
            if event.keyCode == 53 {
                if let pane = preview as? TranscriptPane, let bar = pane.search.bar {
                    pane.search.findBarClose(bar)
                } else if let source = preview as? SourceViewer, let bar = source.searchBar {
                    source.findBarClose(bar)
                } else {
                    terminalConsole.closePreview(restoreParent: true)
                }
                return
            }
            if firstResponder is PromptTerminal {
                _ = makeFirstResponder(preview.focusTarget)
                return
            }
            if preview is FilePreview, event.keyCode == 49, firstResponder === preview.focusTarget,
                event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
            {
                terminalConsole.browser?.preview()
                return
            }
        }
        if event.type == .keyDown, let term = firstResponder as? PromptTerminal {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let command = flags == .command
            let option = flags == .option
            var sequence: String?
            switch event.keyCode {
            case 51 where command: sequence = "\u{15}"
            case 51 where option: sequence = "\u{17}"
            case 123 where command: sequence = "\u{1}"
            case 124 where command: sequence = "\u{5}"
            case 123 where option: sequence = "\u{1b}b"
            case 124 where option: sequence = "\u{1b}f"
            default: break
            }
            if let sequence, term.owner?.atPrompt == true {
                term.send(txt: sequence)
                return
            }
        }
        super.sendEvent(event)
    }
}
