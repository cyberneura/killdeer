import Foundation
import XCTest
@testable import KilldeerCore

final class ChatMarkdownTests: XCTestCase {
    func testHeadingInlineStylesAndLineBreaks() throws {
        let document = ChatMarkdown("# Load **report**\n\nCPU is *high* with `codex`.\nSecond line")
        XCTAssertEqual(document.blocks.count, 2)
        guard case let .heading(level, heading) = document.blocks.first?.content,
              case let .text(body) = document.blocks.last?.content else {
            return XCTFail("Expected a heading and a paragraph")
        }
        XCTAssertEqual(level, 1)
        XCTAssertEqual(String(heading.characters), "Load report")
        XCTAssertTrue(heading.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertEqual(String(body.characters), "CPU is high with codex.\nSecond line")
        XCTAssertTrue(body.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
    }

    func testListMarkersAndNestedQuotes() {
        let document = ChatMarkdown("""
        2. First

           Second paragraph
           - Nested item

        3. Next

        > Quote
        >
        > > Nested quote
        """)
        XCTAssertEqual(document.blocks.map(\.listMarker), ["2.", nil, "•", "3.", nil, nil])
        XCTAssertEqual(document.blocks.map(\.listDepth), [1, 1, 2, 1, 0, 0])
        XCTAssertEqual(document.blocks.map(\.quoteDepth), [0, 0, 0, 0, 1, 2])
    }

    func testCodeBlockStillRendersWhileStreaming() {
        let document = ChatMarkdown("~~~swift\nlet cpu = 80\n\n    print(cpu)")
        guard case let .code(language, text) = document.blocks.first?.content else {
            return XCTFail("Expected an unfinished fence to render as code")
        }
        XCTAssertEqual(language, "swift")
        XCTAssertEqual(text.trimmingCharacters(in: .newlines), "let cpu = 80\n\n    print(cpu)")
    }

    func testTablePreservesEmptyCellsAndAlignment() {
        let document = ChatMarkdown("""
        | Metric | Value | Note |
        | :--- | ---: | :---: |
        | CPU | 90% | |
        | RAM | | Fine |
        """)
        guard case let .table(columns, rows) = document.blocks.first?.content else {
            return XCTFail("Expected a table")
        }
        XCTAssertEqual(columns.map(\.alignment), [.left, .right, .center])
        XCTAssertEqual(rows.map { $0.map { String($0.characters) } }, [
            ["Metric", "Value", "Note"], ["CPU", "90%", ""], ["RAM", "", "Fine"]
        ])
    }

    func testKeepsWebLinksAndLeavesLocalLinksAndImagesAsText() {
        let document = ChatMarkdown("[Web](https://example.test) [Local](file:///tmp/file) ![Image](https://example.test/image.png)")
        guard case let .text(body) = document.blocks.first?.content else {
            return XCTFail("Expected a paragraph")
        }
        XCTAssertEqual(String(body.characters), "Web Local Image")
        XCTAssertEqual(body.runs.compactMap(\.link), [URL(string: "https://example.test")!])
        XCTAssertFalse(body.runs.contains { $0.imageURL != nil })
    }
}
