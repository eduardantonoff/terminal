import SwiftUI

struct FeishuSidebar: View {
    @ObservedObject var thread: FeishuThread
    @ObservedObject var inbox: FeishuInbox
    @Binding var rows: RecentRows
    private let type = Font(SidebarStyle.font)

    var body: some View {
        VStack(alignment: .leading, spacing: SidebarHeading.gap) {
            let unread = inbox.unread.count
            SidebarHeading(
                title: SidebarHeading.messages, value: unread > 0 ? String(unread) : nil,
                valueLabel: "\(unread) unread conversations")
            if let status = inbox.message { Text(status).opacity(0.82).padding(.horizontal, SidebarHeading.inset) }
            if inbox.busy {
                Text("Connecting…").opacity(0.7).padding(.horizontal, SidebarHeading.inset)
            } else if let mailbox = inbox.mailbox {
                if inbox.rows.isEmpty {
                    if inbox.message == nil {
                        Text(inbox.loading ? "Reading messages…" : "No recent messages").opacity(0.66)
                            .padding(.horizontal, SidebarHeading.inset)
                    }
                } else {
                    GeometryReader { space in
                        SidebarRows(rows: $rows, count: inbox.rows.count, maxHeight: space.size.height) {
                            messages(mailbox)
                        }
                    }
                }
            } else {
                Button("Connect Lark…") {
                    if let window = thread.console?.window { inbox.signIn(window) }
                }.frame(height: 23).padding(.horizontal, SidebarHeading.inset)
            }
        }
        .buttonStyle(.plain).font(type).foregroundColor(Color(nsColor: inkColor))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(.dark)
    }

    // A plain macOS List adds half its table column spacing on either side
    // of the cell, even with zero row insets. Keep native swipe actions.
    private static let rowInsets: EdgeInsets = {
        let table = NSTableView()
        table.style = .plain
        let half = table.intercellSpacing.width / 2
        return EdgeInsets(top: 0, leading: -floor(half), bottom: 0, trailing: -ceil(half))
    }()

    private func messages(_ mailbox: FeishuMessages) -> some View {
        List {
            ForEach(rows.visible(inbox.rows)) { item in
                let fresh = inbox.unread.contains(item.id)
                let selected = thread.row?.id == item.id
                Button {
                    thread.open(item)
                } label: {
                    SidebarThread(
                        title: item.title,
                        subtitle: (item.latest.sender == mailbox.employee ? "You · " : "") + item.latest.text,
                        selected: selected, unread: fresh,
                        metadata: Text(item.latest.date, format: .dateTime.hour().minute()))
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(item.title)
                .contextMenu {
                    Button("Hide until next message") { thread.hide(item) }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button("Hide") { thread.hide(item) }.tint(.gray)
                }
                .frame(height: RecentRows.rowHeight)
                .listRowInsets(Self.rowInsets)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
