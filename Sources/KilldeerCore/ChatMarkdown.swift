import Foundation

/// The block structure from Foundation's Markdown parser. Inline styling
/// stays in the attributed text for the native view to render.
public struct ChatMarkdown {
    public struct Block {
        public enum Content {
            case text(AttributedString)
            case heading(level: Int, text: AttributedString)
            case code(language: String?, text: String)
            case divider
            case table(columns: [PresentationIntent.TableColumn], rows: [[AttributedString]])
        }

        public let content: Content
        public let listDepth: Int
        public let listMarker: String?
        public let quoteDepth: Int
    }

    public let blocks: [Block]

    public init(_ source: String) {
        guard let parsed = try? AttributedString(
            markdown: source, options: .init(failurePolicy: .returnPartiallyParsedIfPossible)
        ), !parsed.characters.isEmpty else {
            blocks = source.isEmpty ? [] : [
                Block(content: .text(AttributedString(source)), listDepth: 0, listMarker: nil, quoteDepth: 0)
            ]
            return
        }

        let chunks = parsed.runs[\.presentationIntent].map { intent, range in
            Chunk(components: intent?.components ?? [], text: Self.displayText(AttributedString(parsed[range])))
        }
        var blocks: [Block] = []
        var seenItems: Set<Int> = []
        var index = chunks.startIndex

        while index < chunks.endIndex {
            let chunk = chunks[index]
            let components = chunk.components
            let content: Block.Content
            if let table = components.first(where: { if case .table = $0.kind { return true }; return false }),
               case let .table(columns) = table.kind {
                let cells = chunks[index...].prefix { $0.components.contains(table) }
                content = .table(columns: columns, rows: Self.tableRows(cells, columnCount: columns.count))
                index += cells.count
            } else {
                content = chunk.content
                index += 1
            }

            let listItems = components.indices.filter { if case .listItem = components[$0].kind { return true }; return false }
            let quoteDepth = components.filter { $0.kind == .blockQuote }.count
            var marker: String?
            if let item = listItems.first,
               case let .listItem(ordinal) = components[item].kind,
               seenItems.insert(components[item].identity).inserted {
                let ordered = components.dropFirst(item + 1).first?.kind == .orderedList
                marker = ordered ? "\(ordinal)." : "•"
            }
            blocks.append(Block(content: content, listDepth: listItems.count, listMarker: marker, quoteDepth: quoteDepth))
        }
        self.blocks = blocks
    }

    private struct Chunk {
        let components: [PresentationIntent.IntentType]
        let text: AttributedString

        var content: Block.Content {
            switch components.first?.kind {
            case let .header(level): .heading(level: level, text: text)
            case let .codeBlock(language): .code(language: language, text: String(text.characters))
            case .thematicBreak: .divider
            default: .text(text)
            }
        }
    }

    private static func displayText(_ text: AttributedString) -> AttributedString {
        var display = AttributedString()
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.softBreak) == true {
                display.append(AttributedString("\n"))
                continue
            }
            var fragment = AttributedString(text[run.range])
            fragment.presentationIntent = nil
            fragment.imageURL = nil
            if let link = run.link, !["http", "https"].contains(link.scheme?.lowercased() ?? "") {
                fragment.link = nil
            }
            display.append(fragment)
        }
        return display
    }

    private static func tableRows(_ cells: ArraySlice<Chunk>, columnCount: Int) -> [[AttributedString]] {
        var rows: [[AttributedString]] = []
        for cell in cells {
            guard cell.components.count >= 2,
                  case let .tableCell(column) = cell.components[0].kind,
                  (0..<columnCount).contains(column) else { continue }
            let row: Int
            switch cell.components[1].kind {
            case .tableHeaderRow: row = 0
            case .tableRow(let index): row = index
            default: continue
            }
            while rows.count <= row {
                rows.append(Array(repeating: AttributedString(), count: columnCount))
            }
            rows[row][column].append(cell.text)
        }
        return rows
    }
}
