package com.nextlevelbuilder.dewee.core

/** Tells from a chat's history which of several sent messages it holds. */
object ArrivedTurns {
    private val WHITESPACE = Regex("\\s+")

    /**
     * The ids of the [turns] (in the order they were sent) that are among [stored], the person's
     * messages in the chat's history, oldest first.
     *
     * Each stored message counts for one turn only, and only if it came after the ones known before
     * that turn. Messages already known to be there take theirs first and equal words go before
     * contained ones, longest first, so a short message is not found inside another one's words.
     */
    fun among(stored: List<String>, turns: List<SentTurn>): Set<String> {
        val messages = stored.map(::comparable)
        val taken = mutableMapOf<String, Int>()

        fun take(turn: SentTurn, matches: (String) -> Boolean) {
            if (turn.id in taken) return
            // The Gateway shortened the chat meanwhile: only its newest messages can be these turns'.
            val from = if (stored.size < turn.messagesBefore) {
                val later = turns.drop(turns.indexOf(turn) + 1).count { it.id in taken }
                (stored.size - 1 - later).coerceAtLeast(0)
            } else {
                turn.messagesBefore
            }
            val index = (from until messages.size).firstOrNull { it !in taken.values && matches(messages[it]) } ?: return
            taken[turn.id] = index
        }

        for (group in listOf(turns.filter { it.settled }, turns.filterNot { it.settled })) {
            group.asReversed().forEach { turn ->
                val words = comparable(turn.text)
                take(turn) { it == words }
            }
            group.asReversed().sortedByDescending { it.text.length }.forEach { turn ->
                val words = comparable(turn.text)
                take(turn) { words in it }
            }
        }
        return taken.keys
    }

    /** The server may store other spacing than was typed; that is still the same message. */
    private fun comparable(text: String) = text.split(WHITESPACE).filter { it.isNotEmpty() }.joinToString(" ")
}
