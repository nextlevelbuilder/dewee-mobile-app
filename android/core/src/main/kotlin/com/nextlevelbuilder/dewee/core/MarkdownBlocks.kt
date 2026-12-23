package com.nextlevelbuilder.dewee.core

/**
 * A reply split into paragraphs, headings, list items, tables and fenced code, so code renders monospaced and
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

    /** A line that starts with one to six `#`; [text] is inline Markdown. */
    data class Heading(val level: Int, val text: String) : MarkdownBlock

    data class Code(val language: String?, val code: String) : MarkdownBlock

    /** A pipe table. Every row has as many cells of inline Markdown as [header]; [alignEnd] marks number-like columns. */
    data class Table(val header: List<String>, val alignEnd: List<Boolean>, val rows: List<List<String>>) : MarkdownBlock

    /**
     * Lines that start with `>`. [callout] is set when the first line names one this build knows;
     * any other name stays an ordinary quote with its text.
     */
    data class Quote(val callout: MarkdownCallout?, val title: String?, val blocks: List<MarkdownBlock>) : MarkdownBlock

    companion object {
        fun split(text: String): List<MarkdownBlock> = split(text, 0)

        private fun split(text: String, depth: Int): List<MarkdownBlock> {
            val blocks = mutableListOf<MarkdownBlock>()
            val prose = mutableListOf<String>()
            val code = mutableListOf<String>()
            val quoted = mutableListOf<String>()
            var fenceMarker: String? = null
            var fenceLanguage: String? = null

            for (line in text.split('\n')) {
                val trimmed = line.trimStart(' ')
                val open = fenceMarker
                if (open == null && depth < MAXIMUM_QUOTE_DEPTH && trimmed.startsWith('>')) {
                    if (quoted.isEmpty()) {
                        splitProse(prose, blocks)
                        prose.clear()
                    }
                    quoted += trimmed.drop(1).removePrefix(" ")
                    continue
                }
                if (quoted.isNotEmpty()) {
                    blocks += quote(quoted, depth)
                    quoted.clear()
                }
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
            if (quoted.isNotEmpty()) blocks += quote(quoted, depth)
            if (fenceMarker != null) {
                blocks += Code(fenceLanguage, code.joinToString("\n"))
            } else {
                splitProse(prose, blocks)
            }
            return blocks
        }

        /** The callout a quote's first line names (`[!WARNING]`, with an optional title after it). */
        private fun quote(lines: List<String>, depth: Int): Quote {
            val first = lines.first().trim()
            val name = if (first.startsWith("[!")) first.drop(2).substringBefore(']', "") else ""
            val callout = MarkdownCallout.entries.firstOrNull { it.name.equals(name, ignoreCase = true) }
                ?: return Quote(null, null, split(lines.joinToString("\n"), depth + 1))
            val title = first.substringAfter(']').trim().ifEmpty { null }
            return Quote(callout, title, split(lines.drop(1).joinToString("\n"), depth + 1))
        }

        /** Text without Markdown syntax, for copying. */
        fun plainText(text: String): String = plainText(split(text))

        /**
         * Text without Markdown syntax. [hiddenAs] stands in for each spoiler, so TalkBack does not
         * read one the person has not revealed; null keeps the words. [calloutName] names a callout.
         */
        fun plainText(
            blocks: List<MarkdownBlock>,
            hiddenAs: String? = null,
            calloutName: (MarkdownCallout) -> String? = { null },
        ): String = blocks.joinToString("\n") { block ->
            when (block) {
                is Paragraph -> MarkdownInline.plain(block.text, hiddenAs)
                is ListItem -> "${block.marker} ${MarkdownInline.plain(block.text, hiddenAs)}"
                is Heading -> MarkdownInline.plain(block.text, hiddenAs)
                is Code -> block.code
                is Table -> (listOf(block.header) + block.rows).joinToString("\n") { row ->
                    row.joinToString("\t") { MarkdownInline.plain(it, hiddenAs) }
                }
                is Quote -> listOfNotNull(
                    block.callout?.let(calloutName),
                    block.title?.let { MarkdownInline.plain(it, hiddenAs) },
                    plainText(block.blocks, hiddenAs, calloutName).ifEmpty { null },
                ).joinToString("\n")
            }
        }

        /** Every inline text of [blocks], quotes included, in reading order. */
        fun inlineTexts(blocks: List<MarkdownBlock>): List<String> = blocks.flatMap { block ->
            when (block) {
                is Paragraph -> listOf(block.text)
                is ListItem -> listOf(block.text)
                is Heading -> listOf(block.text)
                is Code -> emptyList()
                is Table -> block.header + block.rows.flatten()
                is Quote -> listOfNotNull(block.title) + inlineTexts(block.blocks)
            }
        }

        /** Every code block of [blocks], quotes included. */
        fun codeBlocks(blocks: List<MarkdownBlock>): List<Code> = blocks.flatMap { block ->
            when (block) {
                is Code -> listOf(block)
                is Quote -> codeBlocks(block.blocks)
                is Paragraph, is Heading, is ListItem, is Table -> emptyList()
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

        private val HEADING = Regex("""^ {0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$""")
        private val TABLE_RULE = Regex("""^ *\|?(?: *:?-+:? *\|)* *:?-+:? *\|? *$""")

        /**
         * The table that starts at [at] and the number of lines it takes, or null. It needs its rule
         * line with as many columns as the header, so words with a pipe in them, and a table whose
         * rule is still to arrive, stay text.
         */
        private fun table(lines: List<String>, at: Int): Pair<Table, Int>? {
            val rule = lines.getOrNull(at + 1) ?: return null
            if ('|' !in lines[at] || '|' !in rule || !TABLE_RULE.matches(rule)) return null
            val header = cells(lines[at])
            val columns = cells(rule)
            if (columns.size != header.size) return null
            val body = lines.drop(at + 2).takeWhile { it.isNotBlank() && '|' in it }
            val rows = body.map { line ->
                val row = cells(line)
                // A row with too many cells keeps its words in the last one.
                if (row.size > header.size) {
                    row.take(header.size - 1) + row.drop(header.size - 1).joinToString(" ").trim()
                } else {
                    row + List(header.size - row.size) { "" }
                }
            }
            return Table(header, columns.map { it.endsWith(':') && !it.startsWith(':') }, rows) to body.size + 2
        }

        /** The cells of one table line; an escaped pipe belongs to its cell. */
        private fun cells(line: String): List<String> {
            val cells = mutableListOf(StringBuilder())
            var escaped = false
            for (char in line.trim().removePrefix("|")) {
                if (char == '|' && !escaped) cells += StringBuilder() else cells.last().append(char)
                escaped = char == '\\' && !escaped
            }
            if (cells.size > 1 && cells.last().isBlank()) cells.removeAt(cells.lastIndex)
            return cells.map { it.toString().trim() }
        }

        /** Blank lines end a paragraph or item; a heading or table stands alone; a list marker starts an item; any other line right after an item continues it. */
        private fun splitProse(lines: List<String>, into: MutableList<MarkdownBlock>) {
            val paragraph = mutableListOf<String>()
            fun flush() {
                val joined = paragraph.joinToString("\n").trim('\n')
                if (joined.isNotBlank()) into += Paragraph(joined)
                paragraph.clear()
            }
            var inItem = false
            var index = 0
            while (index < lines.size) {
                val line = lines[index]
                val table = table(lines, index)
                index += table?.second ?: 1
                val item = LIST_ITEM.matchEntire(line)
                val heading = HEADING.matchEntire(line)
                val last = into.lastOrNull()
                when {
                    table != null -> {
                        flush()
                        into += table.first
                        inItem = false
                    }
                    heading != null -> {
                        flush()
                        into += Heading(heading.groupValues[1].length, heading.groupValues[2])
                        inItem = false
                    }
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

        /** A quote nested deeper than this keeps its `>` as text. */
        private const val MAXIMUM_QUOTE_DEPTH = 3
    }
}

/** The callouts of GitHub-flavoured Markdown. */
enum class MarkdownCallout { NOTE, TIP, IMPORTANT, WARNING, CAUTION }

/** A run of text with one inline style. [link] is set only for an address the app may open. */
data class MarkdownRun(
    val text: String,
    val bold: Boolean = false,
    val italic: Boolean = false,
    val code: Boolean = false,
    val link: String? = null,
    /** Hidden until the person reveals it. */
    val spoiler: Boolean = false,
)

/**
 * Inline Markdown: `**bold**`, `*italic*`, `` `code` ``, `[text](url)`, `||spoiler||` and backslash
 * escapes.
 *
 * A marker without its closing partner stays literal text, so a reply still streaming shows what
 * arrived. Only links that pass [safeLink] are kept; any other keeps its text and drops the address.
 */
object MarkdownInline {
    fun parse(text: String): List<MarkdownRun> {
        val runs = mutableListOf<MarkdownRun>()
        parseInto(text, MarkdownRun(""), runs)
        return runs
    }

    /** The words without syntax; [hiddenAs], when given, stands in for each spoiler. */
    fun plain(text: String, hiddenAs: String? = null): String {
        val out = StringBuilder()
        var inSpoiler = false
        for (run in parse(text)) {
            if (!run.spoiler || hiddenAs == null) out.append(run.text) else if (!inSpoiler) out.append(hiddenAs)
            inSpoiler = run.spoiler
        }
        return out.toString()
    }

    /** A link address the app may open: `http` or `https`, to a host, without a user name or password. */
    fun safeLink(address: String): String? = address.takeIf { host(it) != null }

    /**
     * The host [address] opens, or null when the app may not open it. An address with a user name is
     * refused because `https://dewee.sh@evil.example` opens `evil.example`; so is a backslash or a
     * control character, which browsers read differently from people.
     */
    fun host(address: String): String? {
        val scheme = address.substringBefore("://", "").lowercase()
        if (scheme != "https" && scheme != "http") return null
        if (address.any { it.isWhitespace() || it.isISOControl() || it == '\\' }) return null
        val authority = address.substringAfter("://").takeWhile { it != '/' && it != '?' && it != '#' }
        if ('@' in authority) return null
        val host = authority.substringBeforeLast(':', authority).lowercase()
        return host.takeIf { it.isNotEmpty() }
    }

    /**
     * Whether a link's words name another site than the one it opens, as in
     * `[bank.example](https://evil.example)`. The person is then shown the real address first.
     */
    fun isMisleading(label: String, address: String): Boolean {
        val real = host(address)?.removePrefix("www.") ?: return false
        return label.split(' ', '\n', '\t', '(', ')', ',').any { word ->
            val trimmed = word.trim('.', ':', ';', '!', '?', '"', '\'')
            val named = (host(trimmed) ?: host("https://$trimmed"))?.removePrefix("www.") ?: return@any false
            val ending = named.substringAfterLast('.', "")
            ending.length >= 2 && ending.all { it.isLetter() } && named != real && !real.endsWith(".$named")
        }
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
                c == '|' && text.getOrNull(i + 1) == '|' && !style.spoiler -> {
                    val close = closing(text, i, "||")
                    if (close == -1) {
                        buffer.append("||")
                        i += 2
                    } else {
                        flush()
                        parseInto(text.substring(i + 2, close), style.copy(spoiler = true), out)
                        i = close + 2
                    }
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
