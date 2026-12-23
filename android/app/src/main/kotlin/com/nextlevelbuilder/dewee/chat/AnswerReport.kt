package com.nextlevelbuilder.dewee.chat

/**
 * A report about one agent answer. The app has no route that takes one, so the person sends it
 * themselves on the published support page. Everything starts left out: the answer's words go into
 * the report only when the person switches them on, and [text] is exactly what they see first.
 */
data class AnswerReport(
    val answer: String,
    val reason: Reason? = null,
    val note: String = "",
    val includeAnswer: Boolean = false,
    val includeAppDetails: Boolean = false,
) {
    enum class Reason { HARMFUL, WRONG, PRIVATE, OTHER }

    /** The words around the person's choices, in their language. */
    data class Labels(
        val heading: String,
        val reason: String,
        val note: String,
        val answer: String,
        /** App and system version; no account, workspace or chat identifier. */
        val appDetails: String,
    )

    val isReady: Boolean get() = reason != null

    /** The whole report, as it is previewed and copied. */
    fun text(labels: Labels): String = listOfNotNull(
        labels.heading,
        labels.reason,
        note.trim().ifEmpty { null }?.let { "${labels.note}\n$it" },
        answer.takeIf { includeAnswer }?.let { "${labels.answer}\n$it" },
        labels.appDetails.takeIf { includeAppDetails },
    ).joinToString("\n\n")

    companion object {
        /** The published contact page. Nothing of the report is put in the address. */
        const val SUPPORT_PAGE = "https://dewee.sh/contact"
        const val NOTE_MAX = 1_000
        const val ANSWER_MAX = 8_000

        /** A report about [answer], cut where a report would get too long to read or paste. */
        fun about(answer: String): AnswerReport =
            AnswerReport(if (answer.length <= ANSWER_MAX) answer else answer.take(ANSWER_MAX).trimEnd() + "…")
    }
}
