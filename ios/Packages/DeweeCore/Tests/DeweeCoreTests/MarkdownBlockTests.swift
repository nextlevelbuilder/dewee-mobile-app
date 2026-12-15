import DeweeCore
import XCTest

final class MarkdownBlockTests: XCTestCase {
    func testProseAndFencedCodeAreSplit() {
        let blocks = MarkdownBlock.split("**Doanh thu** tăng 12%.\n\n```sql\nselect sum(total) from orders;\n```\nDone.")
        XCTAssertEqual(blocks, [
            .prose("**Doanh thu** tăng 12%."),
            .code(language: "sql", code: "select sum(total) from orders;"),
            .prose("Done."),
        ])
    }

    func testCodeKeepsIndentationAndBlankLines() {
        let blocks = MarkdownBlock.split("```\nfunc a() {\n\n    return 1\n}\n```")
        XCTAssertEqual(blocks, [.code(language: nil, code: "func a() {\n\n    return 1\n}")])
    }

    func testUnclosedFenceWhileStreamingStaysCode() {
        XCTAssertEqual(
            MarkdownBlock.split("Here:\n```swift\nlet x = 1"),
            [.prose("Here:"), .code(language: "swift", code: "let x = 1")]
        )
    }

    func testTildeFenceAndShorterInnerFence() {
        XCTAssertEqual(
            MarkdownBlock.split("~~~~\n```\ninner\n```\n~~~~"),
            [.code(language: nil, code: "```\ninner\n```")]
        )
    }

    func testInlineBackticksAreNotAFence() {
        XCTAssertEqual(MarkdownBlock.split("Use ``` inline ` here"), [.prose("Use ``` inline ` here")])
        XCTAssertEqual(MarkdownBlock.split("```js `x`"), [.prose("```js `x`")])
    }

    func testEmptyAndWhitespaceOnlyTextHasNoBlocks() {
        XCTAssertEqual(MarkdownBlock.split(""), [])
        XCTAssertEqual(MarkdownBlock.split("  \n\n "), [])
    }
}
