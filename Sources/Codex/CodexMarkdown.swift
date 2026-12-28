import SwiftUI

struct CodexAnswerView: View {
    let blocks: [CodexBlock]
    @ObservedObject var search: TranscriptFind
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { index in
                block(blocks[index])
                    .padding(.top, gap(before: index))
                    .id(blocks[index].id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(Font(PaneTypography.body)).foregroundColor(Color(white: 0.82))
        .lineSpacing(PaneTypography.lineSpacing).textSelection(.enabled).tint(Color(nsColor: brightInk))
    }

    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let previous = blocks[index - 1], current = blocks[index]
        if current.style == .heading { return 24 }
        if previous.style == .heading { return 10 }
        if current.marker != nil && previous.marker != nil { return 4 }
        return 12
    }

    @ViewBuilder private func block(_ block: CodexBlock) -> some View {
        let text = search.text(block.content, id: block.id)
        switch block.style {
        case .heading:
            text.font(Font(displayFont(16, bold: true))).foregroundColor(Color(white: 0.97))
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        case .paragraph:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let marker = block.marker {
                    Text(verbatim: marker).foregroundColor(Color(white: 0.56))
                        .fixedSize().frame(minWidth: 14, alignment: .leading)
                }
                text.fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(max(0, block.depth - 1)) * 20)
            .frame(maxWidth: 620, alignment: .leading)
        case .code:
            ScrollView(.horizontal) {
                text.font(Font(displayFont(12.5))).foregroundColor(Color(white: 0.87))
                    .fixedSize().padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .padding(.leading, 17)
            .overlay(alignment: .leading) { Color.white.opacity(0.3).frame(width: 1) }
        case .table(let table):
            CodexTableView(table: table, blockID: block.id, search: search, width: width)
        }
    }
}

extension CodexTable {
    static let gap: CGFloat = 14

    var shortLastColumn: Bool { columns.count >= 3 && (lengths.last ?? 0) <= 10 }

    // Reserve space for compact values, then share the rest between prose columns.
    // Switch to stacked rows before the text is squeezed to a word per line.
    func widths(in width: CGFloat) -> [CGFloat]? {
        let available = width - Self.gap * CGFloat(columns.count - 1)
        let desired = lengths.map { CGFloat(min(40, max(5, $0))) * 8 }
        let minimum = desired.map { min($0, 144) }
        let remaining = available - minimum.reduce(0, +)
        guard remaining >= 0 else { return nil }
        let weights = desired.map { $0 > 144 ? $0 : 0 }
        let total = weights.reduce(0, +)
        return minimum.indices.map { i in
            minimum[i] + remaining * (total > 0 ? weights[i] / total : 1 / CGFloat(columns.count))
        }
    }
}

private struct CodexTableView: View {
    let table: CodexTable
    let blockID: String
    @ObservedObject var search: TranscriptFind
    let width: CGFloat

    var body: some View {
        let widths = table.widths(in: width)
        VStack(alignment: .leading, spacing: widths == nil ? 14 : 10) {
            ForEach(table.rows.indices, id: \.self) { row in
                Group {
                    if let widths {
                        HStack(alignment: .top, spacing: CodexTable.gap) {
                            ForEach(table.columns.indices, id: \.self) { column in
                                let alignment = alignment(for: column)
                                cell(row, column)
                                    .multilineTextAlignment(alignment.text)
                                    .frame(width: widths[column], alignment: alignment.frame)
                            }
                        }
                    } else {
                        stacked(row)
                    }
                }
                .padding(.bottom, row == 0 ? 6 : 0)
                .overlay(alignment: .bottom) {
                    if row == 0 { Color.white.opacity(0.13).frame(height: 1) }
                }
            }
        }
    }

    private func alignment(for column: Int) -> (text: TextAlignment, frame: Alignment) {
        switch table.columns[column].alignment {
        case .center: return (.center, .center)
        case .right: return (.trailing, .trailing)
        default:
            return table.shortLastColumn && column == table.columns.count - 1
                ? (.trailing, .trailing) : (.leading, .leading)
        }
    }

    private func stacked(_ row: Int) -> some View {
        let last = table.columns.count - 1
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: CodexTable.gap) {
                cell(row, 0).bold(row != 0)
                Spacer(minLength: 0)
                if table.shortLastColumn { cell(row, last) }
            }
            ForEach(1..<(table.shortLastColumn ? last : last + 1), id: \.self) { column in
                cell(row, column)
            }
        }
    }

    private func cell(_ row: Int, _ column: Int) -> some View {
        let id = table.cellID(blockID, row, column)
        let header = row == 0
        let shade = header ? 0.69 : (column == 0 ? 0.93 : 0.77)
        return search.text(table.rows[row][column], id: id)
            .tracking(header ? 0.9 : 0)
            .textCase(header ? .uppercase : nil)
            .font(Font(displayFont(header ? 11 : 12.5)))
            .foregroundColor(Color(white: shade))
            .fixedSize(horizontal: false, vertical: true)
            .id(id)
    }
}
