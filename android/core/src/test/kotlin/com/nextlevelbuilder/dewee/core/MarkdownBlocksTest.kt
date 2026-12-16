package com.nextlevelbuilder.dewee.core

import com.nextlevelbuilder.dewee.core.MarkdownBlock.Code
import com.nextlevelbuilder.dewee.core.MarkdownBlock.ListItem
import com.nextlevelbuilder.dewee.core.MarkdownBlock.Paragraph
import org.junit.Assert.assertEquals
import org.junit.Test

class MarkdownBlocksTest {
    // Blocks (the fence cases mirror the iOS client's MarkdownBlockTests)

    @Test
    fun proseAndFencedCodeAreSplit() {
        assertEquals(
            listOf(
                Paragraph("**Doanh thu** tăng 12%."),
                Code("sql", "select sum(total) from orders;"),
                Paragraph("Done."),
            ),
            MarkdownBlock.split("**Doanh thu** tăng 12%.\n\n```sql\nselect sum(total) from orders;\n```\nDone."),
        )
    }

    @Test
    fun codeKeepsIndentationAndBlankLines() {
        assertEquals(listOf(Code(null, "fun a() {\n\n    return 1\n}")), MarkdownBlock.split("```\nfun a() {\n\n    return 1\n}\n```"))
    }

    @Test
    fun unclosedFenceWhileStreamingStaysCode() {
        assertEquals(listOf(Paragraph("Here:"), Code("kotlin", "val x = 1")), MarkdownBlock.split("Here:\n```kotlin\nval x = 1"))
    }

    @Test
    fun tildeFenceAndShorterInnerFence() {
        assertEquals(listOf(Code(null, "```\ninner\n```")), MarkdownBlock.split("~~~~\n```\ninner\n```\n~~~~"))
    }

    @Test
    fun inlineBackticksAreNotAFence() {
        assertEquals(listOf(Paragraph("Use ``` inline ` here")), MarkdownBlock.split("Use ``` inline ` here"))
        assertEquals(listOf(Paragraph("```js `x`")), MarkdownBlock.split("```js `x`"))
    }

    @Test
    fun emptyAndWhitespaceOnlyTextHasNoBlocks() {
        assertEquals(emptyList<MarkdownBlock>(), MarkdownBlock.split(""))
        assertEquals(emptyList<MarkdownBlock>(), MarkdownBlock.split("  \n\n "))
    }

    @Test
    fun blankLinesSeparateParagraphsAndSingleBreaksStay() {
        assertEquals(
            listOf(Paragraph("Line one\nline two"), Paragraph("Next paragraph")),
            MarkdownBlock.split("Line one\nline two\n\n\nNext paragraph"),
        )
    }

    @Test
    fun bulletAndNumberedListsWithNestingAndContinuation() {
        assertEquals(
            listOf(
                Paragraph("Việc cần làm:"),
                ListItem("•", 0, "Gửi báo cáo"),
                ListItem("•", 1, "kèm **số liệu**\nvà biểu đồ"),
                ListItem("•", 0, "Gọi khách"),
                ListItem("1.", 0, "First"),
                ListItem("2.", 0, "Second"),
                Paragraph("After the list"),
            ),
            MarkdownBlock.split(
                "Việc cần làm:\n- Gửi báo cáo\n  * kèm **số liệu**\n    và biểu đồ\n+ Gọi khách\n1. First\n2) Second\n\nAfter the list",
            ),
        )
    }

    @Test
    fun emphasisAtLineStartIsNotAListItem() {
        assertEquals(listOf(Paragraph("**Bold** start\n*italic* start")), MarkdownBlock.split("**Bold** start\n*italic* start"))
    }

    @Test
    fun plainTextDropsSyntaxForTalkBack() {
        assertEquals(
            "Tổng: 12 đơn\n• Xem chi tiết\nselect 1",
            MarkdownBlock.plainText("**Tổng:** _12_ đơn\n- [Xem chi tiết](https://example.com/a)\n```\nselect 1\n```"),
        )
    }

    // Inline

    @Test
    fun boldItalicCodeAndLinks() {
        assertEquals(
            listOf(
                MarkdownRun("Bold", bold = true),
                MarkdownRun(", "),
                MarkdownRun("italic", italic = true),
                MarkdownRun(", "),
                MarkdownRun("x = 1", code = true),
                MarkdownRun(" and "),
                MarkdownRun("docs", link = "https://example.com/docs"),
            ),
            MarkdownInline.parse("**Bold**, *italic*, `x = 1` and [docs](https://example.com/docs)"),
        )
    }

    @Test
    fun nestedEmphasisInsideALink() {
        assertEquals(
            listOf(MarkdownRun("the ", link = "http://example.com"), MarkdownRun("guide", bold = true, link = "http://example.com")),
            MarkdownInline.parse("[the **guide**](http://example.com)"),
        )
    }

    @Test
    fun unsafeLinkSchemesKeepOnlyTheirText() {
        assertEquals(listOf(MarkdownRun("tap")), MarkdownInline.parse("[tap](javascript:alert)"))
        assertEquals(listOf(MarkdownRun("call")), MarkdownInline.parse("[call](intent://x)"))
        assertEquals(null, MarkdownInline.safeLink("file:///data"))
        assertEquals("HTTPS://example.com", MarkdownInline.safeLink("HTTPS://example.com"))
    }

    @Test
    fun unclosedMarkersWhileStreamingStayLiteral() {
        assertEquals("**partial", MarkdownInline.plain("**partial"))
        assertEquals("a `b", MarkdownInline.plain("a `b"))
        assertEquals("[label](https://exa", MarkdownInline.plain("[label](https://exa"))
        assertEquals("2 * 3 * 4", MarkdownInline.plain("2 * 3 * 4"))
    }

    @Test
    fun snakeCaseAndEscapesStayText() {
        assertEquals(listOf(MarkdownRun("order_total_vnd")), MarkdownInline.parse("order_total_vnd"))
        assertEquals(listOf(MarkdownRun("*not italic*")), MarkdownInline.parse("\\*not italic\\*"))
        assertEquals(listOf(MarkdownRun("under", italic = true)), MarkdownInline.parse("_under_"))
    }
}
