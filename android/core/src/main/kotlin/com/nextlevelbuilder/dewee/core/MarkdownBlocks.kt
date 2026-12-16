package com.nextlevelbuilder.dewee.core

/**
 * A reply split into paragraphs, list items and fenced code, so code renders monospaced and
 * scrolls sideways while prose keeps inline Markdown (bold, italic, inline code, links).
 *
 * The fence rules match the iOS client's `MarkdownBlock.split`. Model output is untrusted text:
 * this only splits it, it never interprets HTML or runs anything. An unclosed fence (a reply still
 * streaming) keeps the rest as code, so the layout does not jump when the closing fence arrives.
 */
sealed interface MarkdownBlock {
    /** Inline Markdown; the text's own single line breaks are kept. */
    data class Paragraph(val text: String) : MarkdownBlock

    /** One list item: its marker ("•", or the item's own number such as "2."), nesting depth and inline Markdown. */
    data class ListItem(val marker: String, val depth: Int, val text: String) : MarkdownBlock

    data class Code(val language: String?, val code: String) : MarkdownBlock

    companion object {
        fun split(text: String): List<MarkdownBlock> {
            val blocks = mutableListOf<MarkdownBlock>()
            val prose = mutableListOf<String>()
            val code = mutableListOf<String>()
            var fenceMarker: String? = null
            var fenceLanguage: String? = null

            for (line in text.split('\n')) {
                val trimmed = line.trimStart(' ')
                val open = fenceMarker
                if (open != null) {
                    if (trimmed.startsWith(open) && trimmed.trimStart(open[0]).isBlank()) {
                        blocks += Code(fenceLanguage, code.joinToString("\n"))
                        code.clear()
                        fenceMarker = null
                    } else {
                        code += line
                    }
                } else {
                    val marker = fenceMarker(trimmed)
                    if (marker != null) {
                        splitProse(prose, blocks)
                        prose.clear()
                        fenceMarker = marker
                        fenceLanguage = trimmed.drop(marker.length).trim().split(' ').first().ifEmpty { null }
                    } else {
                        prose += line
                    }
                }
            }
            if (fenceMarker != null) {
                blocks += Code(fenceLanguage, code.joinToString("\n"))
            } else {
                splitProse(prose, blocks)
            }
            return blocks
        }

        /** Text without Markdown syntax, for TalkBack and copying. */
        fun plainText(text: String): String = split(text).joinToString("\n") { block ->
            when (block) {
                is Paragraph -> MarkdownInline.plain(block.text)
                is ListItem -> "${block.marker} ${MarkdownInline.plain(block.text)}"
                is Code -> block.code
            }
        }

        /** "```" or "~~~" (three or more), as CommonMark fences. */
        private fun fenceMarker(line: String): String? {
            for (char in charArrayOf('`', '~')) {
                val run = line.takeWhile { it == char }
                if (run.length >= 3) {
                    // A backtick fence's info string cannot contain a backtick.
                    if (char == '`' && line.drop(run.length).contains('`')) return null
                    return run
                }
            }
            return null
        }

        private val LIST_ITEM = Regex("""^( *)([-*+]|\d{1,9}[.)])[ \t]+(.*)$""")

        /** Blank lines end a paragraph or item; a list marker starts an item; any other line right after an item continues it. */
        private fun splitProse(lines: List<String>, into: MutableList<MarkdownBlock>) {
            val paragraph = mutableListOf<String>()
            fun flush() {
                val joined = paragraph.joinToString("\n").trim('\n')
                if (joined.isNotBlank()) into += Paragraph(joined)
                paragraph.clear()
            }
            var inItem = false
            for (line in lines) {
                val item = LIST_ITEM.matchEntire(line)
                val last = into.lastOrNull()
                when {
                    line.isBlank() -> {
                        flush()
                        inItem = false
                    }
                    item != null -> {
                        flush()
                        val (indent, marker, rest) = item.destructured
                        val shown = if (marker[0].isDigit()) marker.dropLast(1) + "." else "•"
                        into += ListItem(shown, (indent.length / 2).coerceAtMost(MAXIMUM_DEPTH), rest)
                        inItem = true
                    }
                    // An indented line, or an unindented lazy continuation, extends the item.
                    inItem && last is ListItem ->
                        into[into.lastIndex] = last.copy(text = last.text + "\n" + line.trim())
                    else -> {
                        paragraph += line
                        inItem = false
                    }
                }
            }
            flush()
        }

        private const val MAXIMUM_DEPTH = 3
    }
}

/** A run of text with one inline style. [link] is set only for an `http` or `https` address. */
data class MarkdownRun(
    val text: String,
    val bold: Boolean = false,
    val italic: Boolean = false,
    val code: Boolean = false,
    val link: String? = null,
)

/**
 * Inline Markdown: `**bold**`, `*italic*`, `` `code` ``, `[text](url)` and backslash escapes.
 *
 * A marker without its closing partner stays literal text, so a reply still streaming shows what
 * arrived. Only `http` and `https` links are kept; any other scheme keeps its text and drops the
 * address.
 */
object MarkdownInline {
    fun parse(text: String): List<MarkdownRun> {
        val runs = mutableListOf<MarkdownRun>()
        parseInto(text, MarkdownRun(""), runs)
        return runs
    }

    fun plain(text: String): String = parse(text).joinToString("") { it.text }

    /** A link address the app may open: `http` or `https` only. */
    fun safeLink(address: String): String? {
        val scheme = address.substringBefore(':', "").lowercase()
        return address.takeIf { scheme == "https" || scheme == "http" }
    }

    private const val ESCAPABLE = "\\`*_[]()#+-.!~>|"

    private fun parseInto(text: String, style: MarkdownRun, out: MutableList<MarkdownRun>) {
        val buffer = StringBuilder()
        fun flush() {
            if (buffer.isNotEmpty()) out += style.copy(text = buffer.toString())
            buffer.clear()
        }
        var i = 0
        while (i < text.length) {
            val c = text[i]
            when {
                c == '\\' && i + 1 < text.length && text[i + 1] in ESCAPABLE -> {
                    buffer.append(text[i + 1])
                    i += 2
                }
                c == '`' -> {
                    val ticks = text.substring(i).takeWhile { it == '`' }
                    val close = text.indexOf(ticks, i + ticks.length)
                    if (close != -1) {
                        flush()
                        out += style.copy(text = text.substring(i + ticks.length, close), code = true)
                        i = close + ticks.length
                    } else {
                        buffer.append(ticks)
                        i += ticks.length
                    }
                }
                c == '[' && style.link == null -> {
                    val link = link(text, i)
                    if (link == null) {
                        buffer.append(c)
                        i += 1
                    } else {
                        flush()
                        val (label, address, end) = link
                        parseInto(label, style.copy(link = safeLink(address)), out)
                        i = end
                    }
                }
                c == '*' || c == '_' -> {
                    val double = i + 1 < text.length && text[i + 1] == c
                    val delimiter = if (double) "$c$c" else "$c"
                    val close = closing(text, i, delimiter)
                    if (close == -1) {
                        buffer.append(delimiter)
                        i += delimiter.length
                    } else {
                        flush()
                        val inner = text.substring(i + delimiter.length, close)
                        parseInto(inner, if (double) style.copy(bold = true) else style.copy(italic = true), out)
                        i = close + delimiter.length
                    }
                }
                else -> {
                    buffer.append(c)
                    i += 1
                }
            }
        }
        flush()
    }

    /** `[label](address)` starting at [start]: the label, the address and the index after it. */
    private fun link(text: String, start: Int): Triple<String, String, Int>? {
        var depth = 0
        var i = start
        while (i < text.length) {
            when (text[i]) {
                '\\' -> i += 1
                '[' -> depth += 1
                ']' -> {
                    depth -= 1
                    if (depth == 0) break
                }
                '\n' -> return null
            }
            i += 1
        }
        if (i >= text.length || text.getOrNull(i + 1) != '(') return null
        val close = closingParenthesis(text, i + 2)
        if (close == -1) return null
        val address = text.substring(i + 2, close).trim().substringBefore(' ')
        if (address.isEmpty() || address.contains('\n')) return null
        return Triple(text.substring(start + 1, i), address, close + 1)
    }

    /**
     * The `)` that closes a link address starting at [from], matching balanced parentheses so
     * `https://en.wikipedia.org/wiki/Foo_(bar)` stays whole. A backslash escapes the next
     * character. -1 when the address never closes or a line ends first: the text stays literal.
     */
    private fun closingParenthesis(text: String, from: Int): Int {
        var depth = 0
        var i = from
        while (i < text.length) {
            when (text[i]) {
                '\\' -> i += 1
                '(' -> depth += 1
                ')' -> if (depth == 0) return i else depth -= 1
                '\n' -> return -1
            }
            i += 1
        }
        return -1
    }

    /**
     * Where [delimiter] opened at [start] closes, or -1. It opens only before a non-space and
     * closes only after one; `_` also needs a word boundary, so snake_case stays text.
     */
    private fun closing(text: String, start: Int, delimiter: String): Int {
        val after = start + delimiter.length
        if (after >= text.length || text[after].isWhitespace()) return -1
        val underscore = delimiter[0] == '_'
        if (underscore && start > 0 && text[start - 1].isLetterOrDigit()) return -1
        var from = after + 1
        while (true) {
            val close = text.indexOf(delimiter, from)
            if (close == -1) return -1
            val next = close + delimiter.length
            val single = delimiter.length == 1
            val partOfDouble = single && (text.getOrNull(next) == delimiter[0] || text[close - 1] == delimiter[0])
            val wordAfter = underscore && text.getOrNull(next)?.isLetterOrDigit() == true
            if (!text[close - 1].isWhitespace() && !partOfDouble && !wordAfter) return close
            from = close + 1
        }
    }
}
