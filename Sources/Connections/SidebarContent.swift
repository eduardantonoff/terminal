import SwiftUI

extension SidebarStyle {
    static let nameFont = displayFont(10)
    static let nameColor = brightInk.withAlphaComponent(0.97)
    static let secondaryAlpha: CGFloat = 0.74
    static let metadataAlpha: CGFloat = 0.68
    static let sectionSpacing: CGFloat = 19
}

struct SidebarThread: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let unread: Bool
    var working = false
    var urgent = false
    var metadata: Text?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("reading") private var reading = false

    private var pulse: Bool { working && !reduceMotion && !reading }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(verbatim: title).font(Font(SidebarStyle.nameFont))
                    .foregroundColor(Color(nsColor: SidebarStyle.nameColor))
                if unread || pulse {
                    SidebarDot(pulsing: pulse).id(pulse)
                }
                Spacer(minLength: 0)
                if let metadata {
                    metadata.fixedSize().opacity(urgent ? 1 : SidebarStyle.metadataAlpha)
                } else if working && !pulse {
                    Text("Working").fixedSize()
                }
            }
            Text(verbatim: subtitle).opacity(selected ? 0.88 : SidebarStyle.secondaryAlpha)
        }
        .lineLimit(1).font(Font(SidebarStyle.font))
        .padding(.horizontal, SidebarHeading.inset)
        .frame(height: RecentRows.rowHeight - 4)
        .overlay {
            if selected { SelectionCorners().stroke(lineWidth: 1).allowsHitTesting(false) }
        }
        .contentShape(Rectangle())
    }
}

private struct SidebarDot: View {
    let pulsing: Bool
    @State private var dimmed = false

    var body: some View {
        Circle().fill(Color.white).frame(width: 4, height: 4)
            .shadow(color: .white.opacity(0.8), radius: 3)
            .opacity(dimmed ? 0.36 : 1)
            .accessibilityLabel(pulsing ? "Working" : "Unread")
            .onAppear {
                if pulsing {
                    withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { dimmed = true }
                }
            }
    }
}

struct SelectionCorners: Shape {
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

struct RecentRows {
    var expanded = false
    private let limit = 3
    static let rowHeight: CGFloat = 46

    func visible<Item>(_ items: [Item]) -> ArraySlice<Item> {
        items.prefix(visibleCount(items.count))
    }

    func visibleCount(_ count: Int) -> Int { expanded ? count : min(limit, count) }
    func canExpand(_ count: Int) -> Bool { count > limit }

    func viewportHeight(count: Int, maxHeight: CGFloat) -> CGFloat {
        let footer = canExpand(count) ? SidebarStyle.rowHeight : 0
        let room = max(0, maxHeight - footer)
        let capacity = max(1, floor(room / Self.rowHeight))
        return min(room, min(CGFloat(visibleCount(count)), capacity) * Self.rowHeight)
    }
}

struct SidebarHeading: View {
    @Environment(\.pixelLength) private var pixelLength
    static let height: CGFloat = 22
    static let gap: CGFloat = 6
    static let inset: CGFloat = 9
    static let messages = "MESSAGES"
    let title: String
    var value: String?
    var valueLabel: String?

    var body: some View {
        HStack(spacing: Self.inset) {
            Text(verbatim: title).tracking(1.4)
                .font(Font(SidebarStyle.nameFont)).foregroundColor(Color(nsColor: brightInk).opacity(0.93))
                .fixedSize().accessibilityAddTraits(.isHeader)
            Rectangle().fill(Color(nsColor: brightInk).opacity(0.2))
                .frame(height: pixelLength).accessibilityHidden(true)
            if let value {
                Text(verbatim: value).font(Font(SidebarStyle.font))
                    .foregroundColor(Color(nsColor: inkColor)).fixedSize()
                    .accessibilityLabel(Text(verbatim: valueLabel ?? value))
            }
        }
        .frame(height: Self.height).padding(.horizontal, Self.inset)
    }
}

struct ShowMoreRow: View {
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Text(expanded ? "Show less" : "Show more")
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: SidebarStyle.rowHeight).padding(.horizontal, SidebarHeading.inset)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).font(Font(SidebarStyle.font)).foregroundColor(Color(nsColor: inkColor))
        .opacity(0.69)
    }
}

// The footer stays outside the scroll viewport, even when all rows are shown.
struct SidebarRows<Content: View>: View {
    @Binding var rows: RecentRows
    let count: Int
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        let hasFooter = rows.canExpand(count)
        VStack(spacing: 0) {
            content()
                .frame(height: rows.viewportHeight(count: count, maxHeight: maxHeight))
                .scrollIndicators(.never)
            if hasFooter {
                ShowMoreRow(expanded: rows.expanded) { rows.expanded.toggle() }
            }
        }
        .onChange(of: hasFooter) { if !$0 { rows.expanded = false } }
    }
}

struct SidebarContent: View {
    @ObservedObject var thread: FeishuThread
    @ObservedObject var activity: CodexSelection
    @ObservedObject private var inbox = FeishuInbox.shared
    @State private var messageRows = RecentRows()

    private func codexHeight(in available: CGFloat) -> CGFloat {
        // Share space evenly under pressure, but let Codex use any space left by a short inbox.
        let count = inbox.rows.count
        let footer = messageRows.canExpand(count) ? SidebarStyle.rowHeight : 0
        let rows = CGFloat(max(1, messageRows.visibleCount(count))) * RecentRows.rowHeight
        let desired = SidebarHeading.height + SidebarHeading.gap + rows + footer
        let reserve = inbox.message == nil ? min(desired, available / 2) : available / 2
        return max(0, available - reserve)
    }

    var body: some View {
        GeometryReader { space in
            VStack(spacing: SidebarStyle.sectionSpacing) {
                CodexSidebar(
                    selection: activity, maxHeight: codexHeight(in: space.size.height - SidebarStyle.sectionSpacing))
                FeishuSidebar(thread: thread, inbox: inbox, rows: $messageRows)
            }
        }
    }
}
