package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.MarkdownBlock

/**
 * A ready-made message the person can put into the composer. The choice is made on this device from
 * what is already on screen, by fixed rules: no model is asked and nothing is sent. Choosing one
 * only fills an empty composer; the person still sends it.
 */
enum class ChatSuggestion {
    // An empty chat with Super Agent, which can set things up.
    PLAN_MY_DAY,
    WHAT_NEEDS_ME,
    DRAFT_A_REPLY,
    SET_UP_A_ROUTINE,

    // An empty chat with any other agent.
    WHAT_CAN_YOU_DO,
    HELP_ME_START,
    WHAT_DO_YOU_NEED,

    // After an answer.
    EXPLAIN_THE_CODE,
    SUMMARIZE_THE_FILE,
    MAKE_IT_SHORTER,
    TURN_INTO_STEPS,
    WHAT_NEXT,
    ;

    companion object {
        private const val MAXIMUM_FOLLOW_UPS = 3
        private const val LONG_ANSWER = 600

        /** What to offer for a chat in [state]; empty while there is text, a file, a reply or a problem to deal with. */
        fun offers(state: ChatConversation.State, isSuperAgent: Boolean): List<ChatSuggestion> {
            val busy = state.phase != ChatConversation.Phase.IDLE || state.runsElsewhere || !state.historyLoaded
            if (busy || state.draft.isNotEmpty() || state.files.isNotEmpty() || state.failure != null) return emptyList()
            val last = state.messages.lastOrNull()
                ?: return if (isSuperAgent) {
                    listOf(PLAN_MY_DAY, WHAT_NEEDS_ME, DRAFT_A_REPLY, SET_UP_A_ROUTINE)
                } else {
                    listOf(WHAT_CAN_YOU_DO, HELP_ME_START, WHAT_DO_YOU_NEED)
                }
            val settled = last.delivery == ChatMessage.Delivery.STORED || last.delivery == ChatMessage.Delivery.SENT
            if (last.role != ChatMessage.Role.ASSISTANT || !settled) return emptyList()
            val blocks = MarkdownBlock.split(last.content)
            return buildList {
                if (last.files.isNotEmpty()) add(SUMMARIZE_THE_FILE)
                if (MarkdownBlock.codeBlocks(blocks).isNotEmpty()) add(EXPLAIN_THE_CODE)
                if (last.content.length >= LONG_ANSWER) {
                    add(MAKE_IT_SHORTER)
                    if (blocks.none { it is MarkdownBlock.ListItem }) add(TURN_INTO_STEPS)
                }
                add(WHAT_NEXT)
            }.take(MAXIMUM_FOLLOW_UPS)
        }
    }
}
