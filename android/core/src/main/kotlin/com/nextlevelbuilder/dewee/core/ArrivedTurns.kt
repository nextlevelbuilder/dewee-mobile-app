package com.nextlevelbuilder.dewee.core

import java.text.Normalizer

/** Tells from a chat's history which of several sent messages it holds. */
object ArrivedTurns {
    private val WHITESPACE = Regex("\\s+")

    /** What the Gateway writes after the part it kept of a message above its size limit; half a letter may stand before it. */
    private val SHORTENED = Regex("\uFFFD*\\s*\\[System: Message was truncated from \\d+ to \\d+ characters[^\\]]*\\]$")

    /**
     * The ids of the [turns] (in the order they were sent) that are among [stored], the person's
     * messages in the chat's history, oldest first.
     *
     * Each stored message counts for one turn only, and only if it came after the ones known before
     * that turn. Messages already known to be there take theirs first. Only the same words count:
     * another message may well hold a short one's words, and taking it for that one would lose it.
     * A shortened message that two turns begin with stands for neither, as the other one would be lost.
     */
    fun among(stored: List<String>, turns: List<SentTurn>): Set<String> {
        val messages = stored.map(::comparable)
        val taken = mutableMapOf<String, Int>()

        fun take(turn: SentTurn) {
            val words = comparable(turn.text)
            // The Gateway shortened the chat meanwhile: only its newest messages can be these turns'.
            val from = if (stored.size < turn.messagesBefore) {
                val later = turns.drop(turns.indexOf(turn) + 1).count { it.id in taken }
                (stored.size - 1 - later).coerceAtLeast(0)
            } else {
                turn.messagesBefore
            }
            val index = (from until messages.size).firstOrNull { it !in taken.values && isSame(messages[it], words) } ?: return
            taken[turn.id] = index
        }

        turns.filter { it.settled }.asReversed().forEach(::take)
        turns.filterNot { it.settled }.asReversed().forEach(::take)

        val left = turns.filter { it.id !in taken }
        val unclear = turns.filter { turn ->
            val index = taken[turn.id]
            val words = comparable(turn.text)
            !turn.settled && index != null && messages[index] != words && left.any {
                val isAfter = stored.size >= it.messagesBefore && it.messagesBefore > index
                val others = comparable(it.text)
                !isAfter && others != words && isSame(messages[index], others)
            }
        }
        return taken.keys - unclear.map { it.id }.toSet()
    }

    private fun isSame(stored: String, words: String): Boolean {
        if (stored == words) return true
        val notice = SHORTENED.find(stored) ?: return false
        return notice.range.first > 0 && words.startsWith(stored.substring(0, notice.range.first))
    }

    /**
     * Spacing, line ends, accent composition and a file link's token are not part of the words. Accents
     * stand by themselves, so a letter that was cut from its accent is still the same.
     */
    private fun comparable(text: String) = Normalizer.normalize(ChatFiles.withoutFileTokens(text), Normalizer.Form.NFD)
        .split(WHITESPACE).filter { it.isNotEmpty() }.joinToString(" ")
}
