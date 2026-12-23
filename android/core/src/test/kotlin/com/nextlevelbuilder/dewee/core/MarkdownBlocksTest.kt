package com.nextlevelbuilder.dewee.core

import com.nextlevelbuilder.dewee.core.MarkdownBlock.Code
import com.nextlevelbuilder.dewee.core.MarkdownBlock.Heading
import com.nextlevelbuilder.dewee.core.MarkdownBlock.ListItem
import com.nextlevelbuilder.dewee.core.MarkdownBlock.Paragraph
import com.nextlevelbuilder.dewee.core.MarkdownBlock.Quote
import com.nextlevelbuilder.dewee.core.MarkdownBlock.Table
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
    fun lazyContinuationLineContinuesTheItemUntilABlankLine() {
        assertEquals(
            listOf(ListItem("•", 0, "Gửi báo cáo\ncho khách hàng"), ListItem("1.", 0, "Bước một\nvẫn là bước một"), Paragraph("New paragraph")),
            MarkdownBlock.split("- Gửi báo cáo\ncho khách hàng\n1. Bước một\nvẫn là bước một\n\nNew paragraph"),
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
    fun linkAddressKeepsBalancedParentheses() {
        assertEquals(
            listOf(MarkdownRun("x", link = "https://en.wikipedia.org/wiki/Foo_(bar)")),
            MarkdownInline.parse("[x](https://en.wikipedia.org/wiki/Foo_(bar))"),
        )
        assertEquals(
            listOf(MarkdownRun("x", link = "https://e.com/a_(b_(c))"), MarkdownRun(" then")),
            MarkdownInline.parse("[x](https://e.com/a_(b_(c))) then"),
        )
    }

    @Test
    fun unbalancedLinkParenthesesStaySafe() {
        // An extra ")" closes the address at the first unmatched one and the rest stays text.
        assertEquals(
            listOf(MarkdownRun("x", link = "https://e.com/a"), MarkdownRun(")")),
            MarkdownInline.parse("[x](https://e.com/a))"),
        )
        // An address that never closes is not a link.
        assertEquals("[x](https://e.com/(a)", MarkdownInline.plain("[x](https://e.com/(a)"))
        assertEquals(listOf(MarkdownRun("[x](https://e.com/(a)")), MarkdownInline.parse("[x](https://e.com/(a)"))
        // A line break inside the address ends it.
        assertEquals(null, MarkdownInline.parse("[x](https://e.com/(a\n))").firstOrNull { it.link != null })
        // A balanced but unsafe scheme still keeps only its text.
        assertEquals(listOf(MarkdownRun("tap")), MarkdownInline.parse("[tap](javascript:alert((1)))"))
    }

    @Test
    fun bareUrlsStayTextAsOnIos() {
        assertEquals(listOf(MarkdownRun("See https://example.com.")), MarkdownInline.parse("See https://example.com."))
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

    // Quotes, callouts and spoilers

    @Test
    fun quotesHoldBlocksAndEndWithTheirLines() {
        assertEquals(
            listOf(
                Paragraph("Before"),
                Quote(null, null, listOf(Paragraph("One\ntwo"), Code("js", "x()"), Quote(null, null, listOf(Paragraph("deep"))))),
                Paragraph("After"),
            ),
            MarkdownBlock.split("Before\n> One\n> two\n> ```js\n> x()\n> ```\n>> deep\nAfter"),
        )
    }

    @Test
    fun quoteMarkInsideCodeStaysCode() {
        assertEquals(listOf(Code(null, "> not a quote")), MarkdownBlock.split("```\n> not a quote\n```"))
    }

    @Test
    fun knownCalloutsAreNamedAndUnknownOnesStayQuotes() {
        for (callout in MarkdownCallout.entries) {
            assertEquals(
                listOf(Quote(callout, null, listOf(Paragraph("Text")))),
                MarkdownBlock.split("> [!${callout.name.lowercase()}]\n> Text"),
            )
        }
        assertEquals(listOf(Quote(MarkdownCallout.WARNING, "Mind this", emptyList())), MarkdownBlock.split("> [!WARNING] Mind this"))
        assertEquals(listOf(Quote(null, null, listOf(Paragraph("[!SECRET]\nText")))), MarkdownBlock.split("> [!SECRET]\n> Text"))
    }

    @Test
    fun veryDeepQuotesEndAsText() {
        assertEquals(true, MarkdownBlock.plainText(">".repeat(10_000) + " x").endsWith("x"))
    }

    @Test
    fun spoilersAreMarkedAndHiddenFromTalkBack() {
        assertEquals(
            listOf(MarkdownRun("It is "), MarkdownRun("the ", spoiler = true), MarkdownRun("butler", bold = true, spoiler = true), MarkdownRun(".")),
            MarkdownInline.parse("It is ||the **butler**||."),
        )
        assertEquals("It is hidden.", MarkdownInline.plain("It is ||the **butler**||.", "hidden"))
        assertEquals("It is the butler.", MarkdownInline.plain("It is ||the **butler**||."))
        assertEquals("a || b", MarkdownInline.plain("a || b"))
    }

    @Test
    fun calloutIsSpokenByName() {
        val blocks = MarkdownBlock.split("> [!TIP] Try\n> ||secret||")
        assertEquals("Tip\nTry\nhidden", MarkdownBlock.plainText(blocks, "hidden") { if (it == MarkdownCallout.TIP) "Tip" else null })
        assertEquals("Try\nsecret", MarkdownBlock.plainText(blocks))
    }

    @Test
    fun codeAndInlineTextsInsideQuotesAreFound() {
        val blocks = MarkdownBlock.split("Top\n> [!NOTE] Title\n> - item\n> ```\n> code\n> ```")
        assertEquals(listOf(Code(null, "code")), MarkdownBlock.codeBlocks(blocks))
        assertEquals(listOf("Top", "Title", "item"), MarkdownBlock.inlineTexts(blocks))
    }

    // Link safety

    @Test
    fun addressesThatReadDifferentlyFromWhereTheyGoAreRefused() {
        for (address in listOf(
            "https://dewee.sh@evil.example", "https://evil.example\\@dewee.sh", "javascript:alert(1)", "file:///etc/hosts",
            "intent://x", "https://", "https://a b.example", "content://com.example/x",
        )) {
            assertEquals(address, null, MarkdownInline.safeLink(address))
        }
        assertEquals("dewee.sh", MarkdownInline.host("HTTPS://Dewee.sh:443/a?b#c"))
    }

    @Test
    fun labelThatNamesAnotherSiteIsMisleading() {
        assertEquals(true, MarkdownInline.isMisleading("bank.example", "https://evil.example"))
        assertEquals(true, MarkdownInline.isMisleading("Open https://bank.example/login", "https://evil.example"))
        assertEquals(false, MarkdownInline.isMisleading("dewee.sh", "https://www.dewee.sh/docs"))
        assertEquals(false, MarkdownInline.isMisleading("dewee.sh", "https://docs.dewee.sh"))
        assertEquals(false, MarkdownInline.isMisleading("Read version 1.5 here", "https://dewee.sh"))
    }

    @Test
    fun headingsStandAlone() {
        assertEquals(
            listOf(Heading(2, "Week 51"), Paragraph("All sold."), Heading(3, "Next *steps*"), ListItem("•", 0, "Order")),
            MarkdownBlock.split("## Week 51\nAll sold.\n### Next *steps* ##\n- Order"),
        )
        // No space after the marks, too many of them, or code: not a heading.
        assertEquals(listOf(Paragraph("#51 is open\n####### seven")), MarkdownBlock.split("#51 is open\n####### seven"))
        assertEquals(listOf(Code(null, "# comment")), MarkdownBlock.split("```\n# comment\n```"))
        assertEquals("Week 51\nAll sold.", MarkdownBlock.plainText("## Week **51**\nAll sold."))
    }

    @Test
    fun pipeTableHasHeaderAlignmentAndRows() {
        assertEquals(
            listOf(
                Paragraph("Sales:"),
                Table(listOf("Product", "Sold"), listOf(false, true), listOf(listOf("**Tea**", "12"), listOf("A \\| B", "3"), listOf("Cup", ""))),
                Paragraph("Done."),
            ),
            MarkdownBlock.split("Sales:\n| Product | Sold |\n|:---|---:|\n| **Tea** | 12 |\n| A \\| B | 3 |\n| Cup |\n\nDone."),
        )
        assertEquals("Product\tSold\nTea\t12", MarkdownBlock.plainText("Product | Sold\n--- | ---\n**Tea** | 12"))
        assertEquals(
            listOf(Table(listOf("a", "b"), listOf(false, false), listOf(listOf("1", "2 3")))),
            MarkdownBlock.split("| a | b |\n|---|---|\n| 1 | 2 | 3 |"),
        )
    }

    @Test
    fun wordsWithPipesAndUnfinishedTablesStayText() {
        for (text in listOf("| Product | Sold |", "| Product | Sold |\n|---", "this | that\nor | those", "||secret||\n---", "a | b\n---")) {
            assertEquals(listOf(Paragraph(text)), MarkdownBlock.split(text))
        }
    }
}
