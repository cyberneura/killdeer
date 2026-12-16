import KilldeerCore
import SwiftUI

struct ChatMarkdownView: View, Equatable {
    let source: String

    var body: some View {
        let blocks = ChatMarkdown(source).blocks
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks.indices, id: \.self) { index in
                blockView(blocks[index])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func blockView(_ block: ChatMarkdown.Block) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if block.listDepth > 0 {
                Text(block.listMarker ?? "")
                    .monospacedDigit()
                    .frame(minWidth: 18, alignment: .trailing)
                    .accessibilityHidden(block.listMarker == nil)
            }
            contentView(block.content)
        }
        .padding(.leading, CGFloat(max(0, block.listDepth - 1)) * 18)
        .padding(.leading, CGFloat(block.quoteDepth) * 12)
        .overlay(alignment: .leading) {
            HStack(spacing: 10) {
                ForEach(0..<block.quoteDepth, id: \.self) { _ in
                    Rectangle().fill(.tertiary).frame(width: 2)
                }
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func contentView(_ content: ChatMarkdown.Block.Content) -> some View {
        switch content {
        case .text(let text):
            Text(text)
        case let .heading(level, text):
            Text(text)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
        case let .code(language, text):
            codeBlock(language: language, text: text)
        case .divider:
            Rectangle().fill(.quaternary).frame(height: 1)
        case let .table(columns, rows):
            table(columns: columns, rows: rows)
        }
    }

    private func codeBlock(language: String?, text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let language, !language.isEmpty {
                Text(language).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                Text(verbatim: text.last == "\n" ? String(text.dropLast()) : text)
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
    }

    private func table(columns: [PresentationIntent.TableColumn], rows: [[AttributedString]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow(alignment: .top) {
                        ForEach(columns.indices, id: \.self) { column in
                            let alignment = columnAlignment(columns[column].alignment)
                            Text(rows[row][column])
                                .fontWeight(row == 0 ? .semibold : nil)
                                .padding(.vertical, 5)
                                .frame(maxWidth: 260, alignment: Alignment(horizontal: alignment, vertical: .top))
                                .gridColumnAlignment(alignment)
                        }
                    }
                    if row != rows.indices.last {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func columnAlignment(_ alignment: PresentationIntent.TableColumn.Alignment) -> HorizontalAlignment {
        switch alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        @unknown default: .leading
        }
    }
}
