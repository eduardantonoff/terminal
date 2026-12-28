import SwiftUI

final class FeishuPane: NSHostingView<FeishuConversationView>, TranscriptPane {
    var search: TranscriptFind { rootView.search }
    override var acceptsFirstResponder: Bool { true }
    var focusTarget: NSView { self }
    func willClose() { rootView.thread.leaveConversation() }
}

struct FeishuConversationView: View {
    @ObservedObject var thread: FeishuThread
    let row: FeishuConversation
    let mailbox: FeishuMessages
    let search = TranscriptFind()

    var body: some View {
        VStack(alignment: .leading, spacing: PaneTypography.headerGap) {
            HStack(spacing: 10) {
                Text(verbatim: row.title).lineLimit(1)
                Text(row.group ? "GROUP" : SidebarHeading.messages).font(Font(displayFont(10))).tracking(0.7).opacity(
                    0.6)
                Spacer(minLength: 0)
                if let url = row.chatURL {
                    Link("Open ↗", destination: url).help("Open conversation in Lark").opacity(0.78)
                }
            }
            .font(Font(PaneTypography.header))
            FeishuTranscript(row: row, mailbox: mailbox, items: thread.history, names: thread.names, search: search)
            if let status = thread.status { Text(status).opacity(0.75) }
        }
        .font(Font(PaneTypography.body)).foregroundColor(Color(nsColor: inkColor))
        .buttonStyle(.plain).preferredColorScheme(.dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

}

private struct FeishuTranscript: View {
    let row: FeishuConversation
    let mailbox: FeishuMessages
    let items: [FeishuMessage]
    let names: [String: String]
    @ObservedObject var search: TranscriptFind
    private var rows: [TranscriptFind.Row] {
        items.flatMap { item in
            item.parts.enumerated().compactMap { i, part -> TranscriptFind.Row? in
                guard case .text(let text) = part else { return nil }
                return TranscriptFind.Row("\(item.id):\(i)", text)
            }
        }
    }
    @State private var followsLatest = true

    var body: some View {
        ScrollViewReader { proxy in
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
            .onAppear { search.update(rows) }
            .onChange(of: items) { _ in search.update(rows) }
            .onChange(of: search.target) { hit in
                if let hit { followsLatest = false; proxy.scrollTo(hit.id, anchor: .center) }
            }
        }
    }

    private func transcript(width: CGFloat) -> some View {
        ScrollView {
            messages(width: width)
        }
    }

    private func messages(width: CGFloat) -> some View {
        // History is capped at 30. A lazy stack estimates these variable-height
        // rows when the single inbox message becomes the full history.
        VStack(spacing: 20) {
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
                Text(verbatim: sender).font(Font(PaneTypography.caption)).lineLimit(1).opacity(0.75)
            }
            ForEach(item.parts.indices, id: \.self) { index in
                switch item.parts[index] {
                case .text(let value):
                    let key = "\(item.id):\(index)"
                    search.text(AttributedString(value), id: key).textSelection(.enabled).lineSpacing(
                        PaneTypography.lineSpacing
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, mine ? 16 : 0)
                    .padding(.vertical, mine ? 9 : 0)
                    .background(Color.white.opacity(mine ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 18))
                    .frame(maxWidth: width * (mine ? 0.82 : 0.88), alignment: mine ? .trailing : .leading).id(key)
                case .image(let key):
                    FeishuInlineImage(
                        images: mailbox.images, message: item.id, key: key, alignment: mine ? .trailing : .leading
                    ).id(key)
                }
            }
            Text(item.date, format: .dateTime.hour().minute())
                .font(Font(PaneTypography.caption)).opacity(0.62).padding(.trailing, mine ? 9 : 0)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(mine ? "You" : sender)
    }
}
