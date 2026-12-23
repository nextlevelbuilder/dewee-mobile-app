package com.nextlevelbuilder.dewee.chat

/** Quoting a message in the composer, as Markdown quote lines above what the person writes. */
object ChatQuote {
    const val MAXIMUM_LENGTH = 1_000

    /**
     * [draft] with [text] quoted in front of it. What was already typed is kept. A long message is
     * cut between words, so a quote never fills the message on its own.
     */
    fun into(draft: String, text: String): String {
        val words = text.trim()
        if (words.isEmpty()) return draft
        val kept = if (words.length <= MAXIMUM_LENGTH) words else shortened(words)
        val quote = kept.lines().joinToString("\n") { if (it.isBlank()) ">" else "> $it" }
        return "$quote\n\n$draft"
    }

    private fun shortened(text: String): String {
        val cut = text.take(MAXIMUM_LENGTH).let { if (it.last().isHighSurrogate()) it.dropLast(1) else it }
        val space = cut.indexOfLast { it.isWhitespace() }
        return (if (space > MAXIMUM_LENGTH / 2) cut.take(space) else cut).trimEnd() + "…"
    }
}
