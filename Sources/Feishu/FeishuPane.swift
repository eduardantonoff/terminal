import SwiftUI

final class FeishuPane: NSHostingView<FeishuConversationView>, WorkspacePreview {
    override var acceptsFirstResponder: Bool { true }
    var focusTarget: NSView { rootView.thread.editor ?? self }
    func willClose() { rootView.thread.leaveConversation() }
}

struct FeishuConversationView: View {
    @ObservedObject var thread: FeishuThread
    let row: FeishuConversation
    let mailbox: FeishuMessages

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(verbatim: row.title).lineLimit(1)
                Text(row.group ? "GROUP" : "FEISHU").font(Font(displayFont(10))).tracking(0.7).opacity(0.6)
                Spacer(minLength: 0)
            }
            FeishuTranscript(row: row, mailbox: mailbox, items: thread.history, names: thread.names)
            if let status = thread.status { Text(status).opacity(0.75) }
            if mailbox.canSend && row.identified {
                composer
            } else {
                Text(row.identified ? "Read only · reconnect to send" : "Read only · unknown recipient")
                    .font(Font(displayFont(11))).opacity(0.7)
            }
        }
        .font(Font(displayFont(13))).foregroundColor(Color(nsColor: inkColor))
        .buttonStyle(.plain).preferredColorScheme(.dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    if thread.draft.isEmpty {
                        Text(row.group ? "Message group…" : "Reply…").opacity(0.6).padding(4).allowsHitTesting(false)
                    }
                    ReplyField(thread: thread)
                        .frame(height: min(108, 26 + CGFloat(thread.draft.filter { $0.isNewline }.count) * 18))
                }
                Button(action: thread.send) {
                    Image(systemName: "arrow.up").frame(width: 26, height: 26)
                }.disabled(
                    thread.sending || thread.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || thread.draft.utf16.count > 4000
                )
                .accessibilityLabel("Send to " + row.title)
            }
            .padding(7).padding(.leading, 5)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
            if thread.draft.utf16.count > 4000 { Text("Limit 4,000 characters") }
        }
    }
}

// Give SwiftUI the complete page to measure on first layout. This also keeps
// draft edits out of the transcript's layout dependencies.
private struct FeishuTranscript: View {
    let row: FeishuConversation
    let mailbox: FeishuMessages
    let items: [FeishuMessage]
    let names: [String: String]
    @State private var followsLatest = true

    var body: some View {
        GeometryReader { geometry in
            if #available(macOS 15, *) {
                transcript(width: geometry.size.width)
                    .defaultScrollAnchor(.bottom, for: .initialOffset)
                    .defaultScrollAnchor(followsLatest ? .bottom : nil, for: .sizeChanges)
                    .onScrollPhaseChange { _, phase, context in
                        guard phase == .idle || phase == .interacting else { return }
                        let metrics = context.geometry
                        followsLatest = metrics.visibleRect.maxY >= metrics.contentSize.height - 2
                    }
            } else if #available(macOS 14, *) {
                transcript(width: geometry.size.width).defaultScrollAnchor(.bottom)
            } else {
                // Ventura has no defaultScrollAnchor. Measure the bounded page
                // and follow its bottom as attachments finish laying out.
                ScrollViewReader { reader in
                    ScrollView {
                        messages(width: geometry.size.width)
                            .background(
                                GeometryReader { content in
                                    let frame = content.frame(in: .named("history"))
                                    Color.clear
                                        .onAppear { reader.scrollTo("end", anchor: .bottom) }
                                        .onChange(of: frame) { rect in
                                            if rect.height != frame.height {
                                                if followsLatest { reader.scrollTo("end", anchor: .bottom) }
                                            } else {
                                                followsLatest = rect.maxY <= geometry.size.height + 2
                                            }
                                        }
                                })
                        Color.clear.frame(height: 1).id("end")
                    }.coordinateSpace(name: "history")
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func transcript(width: CGFloat) -> some View {
        ScrollView {
            messages(width: width)
        }
    }

    private func messages(width: CGFloat) -> some View {
        // History is capped at 30. A lazy stack estimates these variable-height
        // rows when the single inbox message becomes the full history.
        VStack(spacing: 21) {
            ForEach(items) { item in
                message(item, width: width)
            }
        }
        .padding(.vertical, 8)
        .padding(.trailing, 8)
    }

    private func message(_ item: FeishuMessage, width: CGFloat) -> some View {
        let mine = item.sender == mailbox.employee
        let sender = names[item.sender] ?? (row.group ? "Member" : row.title)
        return VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
            if row.group && !mine {
                Text(verbatim: sender).font(Font(displayFont(11))).lineLimit(1).opacity(0.75)
            }
            ForEach(item.parts.indices, id: \.self) { index in
                switch item.parts[index] {
                case .text(let value):
                    Text(verbatim: value).textSelection(.enabled).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, mine ? 16 : 0)
                        .padding(.vertical, mine ? 9 : 0)
                        .background(Color.white.opacity(mine ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: width * (mine ? 0.82 : 0.88), alignment: mine ? .trailing : .leading)
                case .image(let key):
                    FeishuInlineImage(
                        images: mailbox.images, message: item.id, key: key, alignment: mine ? .trailing : .leading
                    ).id(key)
                }
            }
            Text(item.date, format: .dateTime.hour().minute())
                .font(Font(displayFont(10))).opacity(0.6).padding(.trailing, mine ? 9 : 0)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mine ? "You" : sender)
    }
}

private struct ReplyField: NSViewRepresentable {
    let thread: FeishuThread

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        let text = scroll.documentView as! NSTextView
        text.isRichText = false
        text.drawsBackground = false
        text.font = displayFont(13)
        text.textColor = inkColor
        text.insertionPointColor = brightInk
        text.textContainerInset = NSSize(width: 0, height: 3)
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        thread.editor = text
        text.delegate = context.coordinator
        text.setAccessibilityLabel("Feishu reply")
        DispatchQueue.main.async { [weak text] in
            if let text, let window = text.window, let pane = window.firstResponder as? FeishuPane,
                text.isDescendant(of: pane)
            {
                window.makeFirstResponder(text)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        text.isEditable = !thread.sending
        if text.string != thread.draft && !text.hasMarkedText() { text.string = thread.draft }
    }

    func makeCoordinator() -> Coordinator { Coordinator(thread) }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let thread: FeishuThread
        init(_ thread: FeishuThread) { self.thread = thread }
        func textDidChange(_ notification: Notification) {
            if let text = notification.object as? NSTextView { thread.draft = text.string }
        }
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.cancelOperation(_:)) { thread.close(); return true }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
                thread.send()
                return true
            }
            return false
        }
    }
}
