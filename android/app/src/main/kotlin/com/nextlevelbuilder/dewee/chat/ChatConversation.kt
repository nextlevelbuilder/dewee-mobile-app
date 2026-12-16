package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.ChatTranscript
import com.nextlevelbuilder.dewee.network.ChatAbortRequest
import com.nextlevelbuilder.dewee.network.ChatHistoryRequest
import com.nextlevelbuilder.dewee.network.ChatRelay
import com.nextlevelbuilder.dewee.network.ChatTurn
import com.nextlevelbuilder.dewee.network.RelayError
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * One chat: its messages, draft, progress and cancellation.
 *
 * Every conversation owns its own stream job, run id and draft, so opening chat B while A is
 * replying leaves A untouched, and stopping B cancels and aborts only B's run (by B's own
 * `session_key` and `run_id`). The stream runs in [scope], which outlives any screen, because the
 * relay aborts a run when its client disconnects: leaving the screen must not stop the reply.
 *
 * Every method is called on [scope]'s dispatcher (the main thread in the app).
 */
class ChatConversation(
    val workspaceId: String,
    sessionKey: String?,
    title: String,
    private val relay: ChatRelay,
    private val drafts: ChatDraftStore,
    private val scope: CoroutineScope,
) {
    enum class Phase { IDLE, LOADING_HISTORY, STREAMING, STOPPING }

    data class State(
        val sessionKey: String?,
        val title: String,
        val messages: List<ChatMessage>,
        val phase: Phase,
        val failure: ChatFailure?,
        val historyLoaded: Boolean,
        val draft: String,
    ) {
        /** Sending waits for the chat's history, so the outcome of a dropped turn can be decided. */
        val canSend: Boolean get() = phase == Phase.IDLE && historyLoaded && draft.isNotBlank()

        val isRunning: Boolean get() = phase == Phase.STREAMING || phase == Phase.STOPPING
    }

    /** Stable local id (navigation, list identity); the session key arrives later for a new chat. */
    val id: String = sessionKey ?: "new-${UUID.randomUUID()}"

    var sessionKey: String? = sessionKey
        private set
    private var title = title
    private var transcript = ChatTranscript()
    private var phase = Phase.IDLE
    private var failure: ChatFailure? = null
    private var historyLoaded = sessionKey == null
    private var draftKey = ChatDraftStore.key(workspaceId, sessionKey ?: ChatDraftStore.NEW_CHAT)
    private var draftText = drafts.draft(draftKey)
    private var runId: String? = null
    private var streamJob: Job? = null

    /** Set by [shutdown]: the conversation is over, so nothing it does may write a draft again. */
    private var isShutDown = false

    /**
     * Counts turns. A run, and the history read after it, act only while their turn is still the
     * latest, so a superseded run can never end, mark or trim a newer turn.
     */
    private var turn = 0

    /**
     * The person's messages in this chat before the current turn (stored, or sent from here and
     * accepted), so a later full read can tell whether this turn's message landed.
     */
    private var userMessagesBeforeTurn = 0

    private val mutableState = MutableStateFlow(snapshot())
    val state: StateFlow<State> = mutableState.asStateFlow()

    /** Called once a new chat receives its session key, so the list can show it. */
    var onSessionStarted: ((ChatConversation) -> Unit)? = null

    /** Called when a reply finished or stopped, so the list can refresh titles and times. */
    var onTurnEnded: ((ChatConversation) -> Unit)? = null

    /** Called whenever [State.isRunning] may have changed, so the list can show who is replying. */
    var onRunningChanged: (() -> Unit)? = null

    val isRunning: Boolean get() = phase == Phase.STREAMING || phase == Phase.STOPPING

    /** True for a new chat nothing was sent from yet. */
    val isUnstartedNewChat: Boolean get() = sessionKey == null && transcript.messages.isEmpty() && !isRunning

    private fun snapshot() = State(sessionKey, title, transcript.messages, phase, failure, historyLoaded, draftText)

    private fun publish() {
        val wasRunning = mutableState.value.isRunning
        mutableState.value = snapshot()
        if (wasRunning != isRunning) onRunningChanged?.invoke()
    }

    // History

    /** Reads the whole chat from the start, page by page. */
    suspend fun loadHistory() {
        val key = sessionKey ?: return
        if (phase != Phase.IDLE) return
        phase = Phase.LOADING_HISTORY
        publish()
        try {
            val fresh = ChatTranscript()
            var cursor: String? = null
            for (attempt in 0 until MAXIMUM_HISTORY_PAGES) {
                val page = relay.chatHistory(workspaceId, ChatHistoryRequest(key, cursor, HISTORY_PAGE_LIMIT))
                fresh.applyHistory(page)
                if (isLastPage(page, cursor)) break
                cursor = page.nextCursor
            }
            if (!isRunning) transcript = fresh
            historyLoaded = true
            if (failure?.recovery == ChatFailure.Recovery.ReloadHistory) failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = ChatFailure(ChatFailure.Kind.HISTORY_UNAVAILABLE, ChatFailure.Recovery.ReloadHistory, (e as? RelayError)?.requestId)
        } finally {
            if (phase == Phase.LOADING_HISTORY) phase = Phase.IDLE
            publish()
        }
    }

    /**
     * Reads what arrived after the last page, for turn [token]. Pages that arrive after a newer
     * turn started are not applied. Returns whether they held a new user message.
     */
    private suspend fun followHistory(token: Int): Boolean {
        val key = sessionKey ?: return false
        var landed = false
        var cursor = transcript.nextCursor
        for (attempt in 0 until MAXIMUM_HISTORY_PAGES) {
            val page = relay.chatHistory(workspaceId, ChatHistoryRequest(key, cursor, HISTORY_PAGE_LIMIT))
            if (token != turn) return false
            if (transcript.applyHistory(page)) landed = true
            publish()
            if (isLastPage(page, cursor)) break
            cursor = page.nextCursor
        }
        historyLoaded = true
        publish()
        return landed
    }

    // Sending

    /** The composer text, written through to the draft store on every change. */
    fun updateDraft(text: String) {
        // After shutdown the drafts were removed for the sign-in that ended; a late keystroke or
        // reconcile must not write one back.
        if (isShutDown) return
        draftText = text
        drafts.setDraft(text, draftKey)
        publish()
    }

    fun send() {
        if (!state.value.canSend) return
        val text = draftText.trim()
        failure = null
        updateDraft("")
        start(text)
    }

    private fun start(text: String) {
        // A new chat waiting for its session key keeps its draft in the workspace's "new" slot,
        // the one slot a relaunch looks in, until `adopt` moves it under the Gateway's key.
        userMessagesBeforeTurn = transcript.messages.count {
            it.role == ChatMessage.Role.USER && it.delivery != ChatMessage.Delivery.NOT_CONFIRMED
        }
        transcript.beginTurn(text)
        phase = Phase.STREAMING
        runId = null
        turn += 1
        val token = turn
        publish()
        streamJob = scope.launch { run(text, token) }
    }

    private suspend fun run(text: String, token: Int) {
        val handle = relay.openChatStream(workspaceId, ChatTurn(message = text, sessionKey = sessionKey))
        // Any frame means the stream opened: the Gateway holds the turn from then on.
        var opened = false
        try {
            handle.events.collect { event ->
                opened = true
                if (token != turn) return@collect
                when (event) {
                    is ChatStreamEvent.Started -> {
                        runId = event.runId
                        if (sessionKey == null) adopt(event.sessionKey)
                    }
                    is ChatStreamEvent.Delta -> {
                        transcript.apply(event)
                        publish()
                    }
                    is ChatStreamEvent.Completed -> {
                        transcript.apply(event)
                        finishTurn(token)
                    }
                    is ChatStreamEvent.Failed -> {
                        transcript.endTurn(stopped = false)
                        end(ChatFailure.from(event, text, handle.requestId))
                    }
                    ChatStreamEvent.Stopped -> {
                        transcript.endTurn(stopped = true)
                        end(ChatFailure(ChatFailure.Kind.ACCESS_ENDED, ChatFailure.Recovery.None, handle.requestId))
                    }
                    is ChatStreamEvent.Violation -> {
                        transcript.endTurn(stopped = false)
                        end(ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), handle.requestId))
                    }
                    is ChatStreamEvent.Thinking, is ChatStreamEvent.ToolCall, is ChatStreamEvent.Skipped -> Unit
                }
            }
            if (token == turn && phase == Phase.STREAMING) {
                // The events ended without a terminal frame the client could read.
                transcript.endTurn(stopped = false)
                end(ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), handle.requestId))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token != turn) return
            transcript.endTurn(stopped = false)
            end(ChatFailure.from(e, text, mayHaveLanded = opened || mayHaveReachedServer(e)))
        }
    }

    private fun mayHaveReachedServer(error: Exception): Boolean = when (error) {
        is RelayError.Network -> error.mayHaveReachedServer
        is RelayError.Malformed -> true
        else -> false
    }

    private fun adopt(key: String) {
        sessionKey = key
        val keyed = ChatDraftStore.key(workspaceId, key)
        // Move only this chat's own text: the "new" slot may since hold another new chat's draft.
        if (draftText.isNotEmpty() && drafts.draft(draftKey) == draftText) drafts.setDraft("", draftKey)
        draftKey = keyed
        drafts.setDraft(draftText, keyed)
        publish()
        onSessionStarted?.invoke(this)
    }

    private suspend fun finishTurn(token: Int) {
        phase = Phase.IDLE
        streamJob = null
        publish()
        onTurnEnded?.invoke(this)
        // Read the stored turn back so ids are the Gateway's and nothing shows twice. If the read
        // fails, the reply stays as sent from this device; if a new turn starts meanwhile, the
        // read is dropped rather than trimming that turn.
        try {
            followHistory(token)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Kept as sent from this device.
        }
    }

    private fun end(outcome: ChatFailure) {
        failure = outcome
        phase = Phase.IDLE
        streamJob = null
        publish()
        onTurnEnded?.invoke(this)
    }

    // Stop

    /** Stops this chat's reply, and only this one. */
    fun stop() {
        if (phase != Phase.STREAMING) return
        phase = Phase.STOPPING
        val key = sessionKey
        val run = runId
        val token = turn
        streamJob?.cancel()
        streamJob = null
        transcript.endTurn(stopped = true)
        publish()
        scope.launch { confirmStop(key, run, token) }
    }

    private suspend fun confirmStop(key: String?, run: String?, token: Int) {
        try {
            // A new chat stopped before `chat.started` has no session yet: closing the stream is
            // the stop (the relay aborts a run whose client went away before it started).
            if (key == null) return
            relay.chatAbort(workspaceId, ChatAbortRequest(key, run))
            try {
                followHistory(token)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // The stop is confirmed; the stopped reply stays as shown.
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = ChatFailure(ChatFailure.Kind.STOP_UNCONFIRMED, ChatFailure.Recovery.StopAgain, (e as? RelayError)?.requestId)
        } finally {
            phase = Phase.IDLE
            publish()
            onTurnEnded?.invoke(this)
        }
    }

    // Retry

    fun retry() {
        val current = failure ?: return
        if (phase != Phase.IDLE) return
        when (val recovery = current.recovery) {
            is ChatFailure.Recovery.Resend -> {
                failure = null
                transcript.dropUnconfirmedTurn()
                start(recovery.text)
            }
            is ChatFailure.Recovery.Reconcile -> {
                failure = null
                publish()
                val token = turn
                scope.launch { reconcile(recovery.text, current.requestId, token) }
            }
            ChatFailure.Recovery.StopAgain -> {
                failure = null
                phase = Phase.STOPPING
                publish()
                val key = sessionKey
                val token = turn
                scope.launch { confirmStop(key, null, token) }
            }
            ChatFailure.Recovery.ReloadHistory -> scope.launch { loadHistory() }
            ChatFailure.Recovery.None -> Unit
        }
    }

    /**
     * A turn of unknown outcome: history decides. The whole chat is read again and the turn
     * counts as landed only if history now holds more of the person's messages than were known
     * before it was sent; then history shows it. Otherwise the text goes back into the composer.
     * Until a read succeeds the decision stays pending (retry reads again), so the text is never
     * lost and never offered for a second send by guesswork.
     *
     * A new chat that never learned its session key cannot be read back: it may already be in the
     * chat list, so the person is sent there instead of being invited to send it twice.
     *
     * The decision belongs to turn [token]. A send that starts before or during the read (the
     * composer is open while the check runs) makes the transcript and the message count describe
     * the new turn, so the check is dropped rather than deciding on them.
     */
    private suspend fun reconcile(text: String, requestId: String?, token: Int) {
        if (token != turn) return
        if (sessionKey == null) {
            failure = ChatFailure(ChatFailure.Kind.CHECK_CHATS, ChatFailure.Recovery.None, requestId)
            publish()
            onTurnEnded?.invoke(this)
            return
        }
        loadHistory()
        if (token != turn) return
        val afterRead = failure
        if (afterRead?.kind == ChatFailure.Kind.HISTORY_UNAVAILABLE) {
            failure = ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), afterRead.requestId ?: requestId)
            publish()
            return
        }
        val stored = transcript.messages.count { it.role == ChatMessage.Role.USER && it.delivery == ChatMessage.Delivery.STORED }
        if (stored <= userMessagesBeforeTurn && draftText.isEmpty()) updateDraft(text) else publish()
    }

    fun dismissFailure() {
        failure = null
        publish()
    }

    /** Ends this conversation's work (workspace switch, sign-out). The relay aborts a run whose client went away. */
    fun shutdown() {
        isShutDown = true
        turn += 1
        streamJob?.cancel()
        streamJob = null
        if (phase == Phase.STREAMING) transcript.endTurn(stopped = true)
        phase = Phase.IDLE
        publish()
    }

    fun updateTitle(newTitle: String) {
        if (title == newTitle) return
        title = newTitle
        publish()
    }

    companion object {
        /** History read in pages of the relay's maximum size when a chat opens. */
        const val HISTORY_PAGE_LIMIT = 200
        const val MAXIMUM_HISTORY_PAGES = 20

        /**
         * The cursors count stored messages, so a page that advanced by fewer than the limit (or
         * not at all) reached the end of the chat.
         */
        fun isLastPage(page: ChatHistoryPage, requested: String?): Boolean {
            if (page.nextCursor == page.cursor || page.nextCursor == requested) return true
            val from = page.cursor.toIntOrNull() ?: return true
            val to = page.nextCursor.toIntOrNull() ?: return true
            return to - from < HISTORY_PAGE_LIMIT
        }
    }
}
