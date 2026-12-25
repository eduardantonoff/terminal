import SwiftUI

private struct SelectionCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        for x in [r.minX, r.maxX] {
            for y in [r.minY, r.maxY] {
                path.move(to: CGPoint(x: x, y: y + (y == r.minY ? 8 : -8)))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + (x == r.minX ? 8 : -8), y: y))
            }
        }
        return path
    }
}

struct FeishuSidebar: View {
    @ObservedObject var thread: FeishuThread
    @ObservedObject private var inbox = FeishuInbox.shared
    @State private var expanded = false
    private let type = Font(SidebarStyle.font)
    private let normal = Font(displayFont(10))

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("FEISHU").tracking(0.7).opacity(0.72)
                Spacer(minLength: 0)
                if !inbox.unread.isEmpty { Text(String(inbox.unread.count)) }
                if inbox.mailbox != nil || inbox.message != nil {
                    Menu {
                        if inbox.mailbox != nil {
                            Button("Refresh", action: inbox.refresh)
                            Button(
                                inbox.banners ? "Disable Feishu Banners" : "Enable Feishu Banners…",
                                action: inbox.toggleBanners)
                        }
                        Button("Disconnect Feishu", action: inbox.disconnect).disabled(thread.sending || inbox.busy)
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 18, height: 22)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Feishu options")
                }
            }.frame(height: 22).padding(.horizontal, 9)
            if let status = inbox.message { Text(status).opacity(0.82).padding(.horizontal, 9) }
            if inbox.busy {
                Text("Connecting…").opacity(0.7).padding(.horizontal, 9)
            } else if let mailbox = inbox.mailbox {
                messages(mailbox)
            } else {
                Button("Connect Feishu…") {
                    if let window = thread.console?.window { inbox.signIn(window) }
                }.frame(height: 23).padding(.horizontal, 9)
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain).font(type).foregroundColor(Color(nsColor: inkColor))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func messages(_ mailbox: FeishuMessages) -> some View {
        List {
            if inbox.rows.isEmpty && inbox.message == nil {
                Text(inbox.loading ? "Reading messages…" : "No recent messages").opacity(0.66)
                    .padding(.horizontal, 9)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            ForEach(expanded ? inbox.rows : Array(inbox.rows.prefix(3))) { item in
                let fresh = inbox.unread.contains(item.id)
                let selected = thread.row?.id == item.id
                Button {
                    thread.open(item)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if fresh {
                                Circle().fill(Color.white).frame(width: 4, height: 4).shadow(
                                    color: .white, radius: 3)
                            }
                            Text(verbatim: item.title).font(fresh || selected ? normal : type).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(item.latest.date, format: .dateTime.hour().minute()).fixedSize()
                                .opacity(0.65)
                        }
                        Text(
                            verbatim: (item.latest.sender == mailbox.employee ? "You · " : item.group ? "@ · " : "")
                                + item.latest.text
                        )
                        .lineLimit(1).opacity(selected ? 0.87 : 0.72)
                    }.padding(.horizontal, 9).padding(.vertical, 8).contentShape(Rectangle())
                }
                .overlay {
                    if selected { SelectionCorners().stroke(lineWidth: 1).allowsHitTesting(false) }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(item.title)
                .contextMenu {
                    Button("Hide until next message") { thread.hide(item) }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button("Hide") { thread.hide(item) }.tint(.gray)
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            if inbox.rows.count > 3 {
                Button(expanded ? "Show less" : "Show more") { expanded.toggle() }
                    .opacity(0.75).frame(height: 25).padding(.horizontal, 9)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
