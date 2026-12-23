package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.ChatTranscript
import com.nextlevelbuilder.dewee.core.SentTurn
import com.nextlevelbuilder.dewee.network.ChatAbortRequest
import com.nextlevelbuilder.dewee.network.ChatHistoryRequest
import com.nextlevelbuilder.dewee.network.ChatRelay
import com.nextlevelbuilder.dewee.network.ChatTurn
import com.nextlevelbuilder.dewee.network.RelayError
import java.util.UUID
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * One chat: its messages, draft, progress and cancellation.
 *
 * Every conversation owns its own stream job, run id and draft, so opening chat B while A is
 * replying leaves A untouched, and stopping B cancels and aborts only B's run (by B's own
 * `session_key` and `run_id`). The stream runs in [scope], which outlives any screen, because the
 * relay may abort a run when its client disconnects: leaving the screen must not stop the reply.
 *
 * A message being sent is kept in [drafts] until its outcome is known, so a relaunch or a workspace
 * switch meanwhile loses nothing: the next conversation of the same chat gives it back, or lets
 * history decide about it. It never sends it again by itself.
 *
 * Nothing the person typed or picked leaves the device before they agreed to it once in this
 * workspace ([AiConsentStore]), whatever led to the send: the button, a retry or a picked file.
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
    private val tools: ChatTools,
) {
    enum class Phase { IDLE, LOADING_HISTORY, STREAMING, STOPPING }

    /** What the reply is doing before its words arrive. */
    enum class Activity { STARTING, THINKING, USING_TOOLS, WRITING }

    /** What the person was about to send when they had not agreed yet. */
    enum class ConsentRequest { MESSAGE, FILES }

    data class State(
        val sessionKey: String?,
        val title: String,
        val messages: List<ChatMessage>,
        val phase: Phase,
        val failure: ChatFailure?,
        val historyLoaded: Boolean,
        val draft: String,
        /** The agent a new chat goes to; null is the workspace's Super Agent. */
        val agentKey: String? = null,
        val files: List<StagedFile> = emptyList(),
        /** True after more files were picked than one message takes. */
        val filesLeftOut: Boolean = false,
        val consentRequest: ConsentRequest? = null,
        /** A reply is running on the Gateway that this device is not following word by word. */
        val runsElsewhere: Boolean = false,
        val activity: Activity = Activity.STARTING,
        /** A message sent before the app was closed is still to be decided from history. */
        val earlierTurnOpen: Boolean = false,
    ) {
        /** Sending waits for the chat's history, so the outcome of a dropped turn can be decided. */
        val canSend: Boolean
            get() = phase == Phase.IDLE && historyLoaded && !runsElsewhere && !earlierTurnOpen && draft.isNotBlank() &&
                files.all { it.status is StagedFile.Status.Ready }

        val isRunning: Boolean get() = phase == Phase.STREAMING || phase == Phase.STOPPING || runsElsewhere

        /** Whether the failure's own action may run now. */
        val canRetry: Boolean
            get() = failure?.canRetry == true && phase == Phase.IDLE &&
                (!runsElsewhere || failure.recovery !is ChatFailure.Recovery.Resend)

        /** The agent is chosen before the first message; afterwards the chat keeps it. */
        val canChooseAgent: Boolean get() = sessionKey == null && messages.isEmpty() && phase == Phase.IDLE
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
    private var agentKey: String? = null
    private var consentRequest: ConsentRequest? = null
    private var activity = Activity.STARTING

    private val attachments = ChatAttachments(scope, { tools.files.uploadChatFile(workspaceId, it) }, ::publish)

    /** The files the latest turn named, until its outcome is known. */
    private var turnFiles: List<StagedFile> = emptyList()

    /** One history read of the whole chat at a time; a second one waits and then reads afresh. */
    private val wholeRead = Mutex()

    private var runsElsewhere = false
    private var elsewhereRunId: String? = null
    private var watchJob: Job? = null
    private var watchedTurn = 0

    /** The server has no run status for this chat, or not for this member; asking again is no use. */
    private var statusRefused = false

    /** A turn of unknown outcome whose decision waits until the run on the Gateway ends. */
    private var undecided: Undecided? = null

    private class Undecided(val text: String, val requestId: String?, val token: Int)

    /** Whether the person is looking at this chat; a run elsewhere is only polled while they are. */
    private var isShown = false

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

    /** The latest turn as [drafts] keeps it, until its outcome is known. */
    private var sentTurn: SentTurn? = null

    /** A turn an earlier run of the app left open; nothing is sent before it is decided. */
    private var earlierTurn: SentTurn? = null

    /** The run the person last asked to stop, so asking again can't stop a newer one. */
    private var stoppedRunId: String? = null

    init {
        drafts.sentTurn(draftKey)?.let(::resumeSentTurn)
    }

    private val mutableState = MutableStateFlow(snapshot())
    val state: StateFlow<State> = mutableState.asStateFlow()

    /** Called once a new chat receives its session key, so the list can show it. */
    var onSessionStarted: ((ChatConversation) -> Unit)? = null

    /** Called when a reply finished or stopped, so the list can refresh titles and times. */
    var onTurnEnded: ((ChatConversation) -> Unit)? = null

    /** Called whenever [State.isRunning] may have changed, so the list can show who is replying. */
    var onRunningChanged: (() -> Unit)? = null

    val isRunning: Boolean get() = phase == Phase.STREAMING || phase == Phase.STOPPING || runsElsewhere

    /** True for a new chat nothing was sent from yet. */
    val isUnstartedNewChat: Boolean get() = sessionKey == null && transcript.messages.isEmpty() && !isRunning

    private fun snapshot() = State(
        sessionKey, title, transcript.messages, phase, failure, historyLoaded, draftText,
        agentKey, attachments.files, attachments.leftOut, consentRequest, runsElsewhere, activity,
        earlierTurnOpen = earlierTurn != null,
    )

    private fun publish() {
        val wasRunning = mutableState.value.isRunning
        mutableState.value = snapshot()
        if (wasRunning != isRunning) onRunningChanged?.invoke()
    }

    // A turn left open by an earlier run of the app

    private fun resumeSentTurn(turn: SentTurn) {
        sentTurn = turn
        when {
            turn.neverLeft -> settleTurn(draft = joined(turn.text))
            sessionKey == null -> {
                // Its chat was never named, so it can't be read back; the words stay readable here.
                showUnconfirmed(turn.text)
                failure = ChatFailure(ChatFailure.Kind.CHECK_CHATS, ChatFailure.Recovery.None, null)
                settleTurn()
            }
            else -> {
                earlierTurn = turn
                userMessagesBeforeTurn = turn.messagesBefore
            }
        }
    }

    /** Decides the earlier turn once the whole chat has been read. */
    private suspend fun decideEarlierTurn() {
        val earlier = earlierTurn ?: return
        if (!historyLoaded || phase != Phase.IDLE || isShutDown) return
        if (hasLanded(earlier.text)) {
            settleTurn()
            publish()
            return
        }
        transcript.dropUnconfirmedTurn()
        showUnconfirmed(earlier.text)
        publish()
        reconcile(earlier.text, null, turn)
    }

    private fun showUnconfirmed(text: String) {
        transcript.beginTurn(text)
        transcript.endTurn(stopped = false)
    }

    /** The turn's outcome is known, so its copy goes; [draft] is the composer text from then on. */
    private fun settleTurn(draft: String = draftText) {
        if (isShutDown) return
        val settled = sentTurn
        sentTurn = null
        earlierTurn = null
        draftText = draft
        // Another new chat may meanwhile use the slot this one was sent from.
        if (settled != null && drafts.sentTurn(draftKey) == settled) drafts.endTurn(draftKey, draft) else drafts.setDraft(draft, draftKey)
    }

    // History

    /**
     * Reads the whole chat from the start, page by page. Returns whether the end was reached, so
     * the caller never decides anything on a part of the chat.
     */
    suspend fun loadHistory(pages: Int = MAXIMUM_HISTORY_PAGES): Boolean = wholeRead.withLock {
        val key = sessionKey ?: return false
        if (phase != Phase.IDLE) return false
        phase = Phase.LOADING_HISTORY
        publish()
        try {
            val fresh = ChatTranscript()
            val complete = readPages(key, null, pages) { page ->
                fresh.applyHistory(page)
                true
            }
            transcript = fresh
            settleHistory(complete)
            complete
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = ChatFailure(ChatFailure.Kind.HISTORY_UNAVAILABLE, ChatFailure.Recovery.ReloadHistory, (e as? RelayError)?.requestId)
            false
        } finally {
            if (phase == Phase.LOADING_HISTORY) phase = Phase.IDLE
            publish()
        }
    }

    /**
     * Follows the pages from [start]. A cursor is opaque: it is only sent back as it came, and the
     * chat ends where a page's next cursor no longer moves on. A page may show nothing (tool output)
     * and still not be the last. Returns whether the end was reached within the bound.
     */
    private suspend fun readPages(
        key: String,
        start: String?,
        pages: Int = MAXIMUM_HISTORY_PAGES,
        onPage: (ChatHistoryPage) -> Boolean,
    ): Boolean {
        var cursor = start
        val seen = mutableSetOf<String>()
        repeat(pages) {
            val page = relay.chatHistory(workspaceId, ChatHistoryRequest(key, cursor, HISTORY_PAGE_LIMIT))
            if (!onPage(page)) return false
            val moved = page.nextCursor != page.cursor && page.nextCursor != cursor
            if (!moved || !seen.add(page.nextCursor)) return true
            cursor = page.nextCursor
        }
        return false
    }

    private fun settleHistory(complete: Boolean) {
        historyLoaded = complete
        val recovery = failure?.recovery
        if (complete) {
            if (recovery == ChatFailure.Recovery.ReloadHistory || recovery == ChatFailure.Recovery.ContinueHistory) failure = null
        } else {
            failure = ChatFailure(ChatFailure.Kind.HISTORY_INCOMPLETE, ChatFailure.Recovery.ContinueHistory, null)
        }
    }

    /**
     * Reads what arrived after the last page, for turn [token]. Pages that arrive after a newer
     * turn started are not applied.
     */
    private suspend fun followHistory(token: Int) {
        val key = sessionKey ?: return
        val complete = readPages(key, transcript.nextCursor) { page ->
            if (token == turn) {
                transcript.applyHistory(page)
                publish()
            }
            token == turn
        }
        if (token != turn) return
        settleHistory(complete)
        publish()
    }

    /** Reads on, and says so when it cannot. */
    private suspend fun continueHistory(token: Int) {
        try {
            followHistory(token)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token != turn || failure != null) return
            failure = ChatFailure(ChatFailure.Kind.HISTORY_UNAVAILABLE, ChatFailure.Recovery.ContinueHistory, (e as? RelayError)?.requestId)
            publish()
        }
    }

    // In front of the person

    /**
     * The chat is on screen: opened, or the app came back to the foreground. What is stored and
     * whether a reply is still running are read again before anything can be sent. This only reads;
     * a turn of unknown outcome is decided here, but never sent again.
     */
    fun onShown() {
        isShown = true
        catchUp()
    }

    fun onHidden() {
        isShown = false
    }

    /** Reads again what may have changed while nobody was following this chat. */
    fun catchUp() {
        if (sessionKey == null || isShutDown || phase != Phase.IDLE) return
        when (failure?.recovery) {
            is ChatFailure.Recovery.Reconcile -> retry()
            // The message is still here to send again; a read would drop its bubble.
            is ChatFailure.Recovery.Resend, ChatFailure.Recovery.StopAgain -> watchRun()
            else -> {
                val token = turn
                scope.launch {
                    if (historyLoaded) continueHistory(token) else loadHistory()
                    decideEarlierTurn()
                    if (token == turn) watchRun()
                }
            }
        }
    }

    // Runs this device does not follow

    private enum class RunAnswer { RUNNING, NONE, UNKNOWN }

    /** Asks the Gateway for the chat's live run. A failed read is unknown, never "nothing runs". */
    private suspend fun readRun(): RunAnswer {
        val key = sessionKey ?: return RunAnswer.NONE
        if (statusRefused || !tools.supports().sessionRunStatus) return RunAnswer.NONE
        return try {
            val status = tools.files.sessionStatus(workspaceId, key)
            elsewhereRunId = status.runId
            if (status.running) RunAnswer.RUNNING else RunAnswer.NONE
        } catch (e: CancellationException) {
            throw e
        } catch (e: RelayError.Server) {
            if (e.status !in STATUS_REFUSALS) return RunAnswer.UNKNOWN
            statusRefused = true
            RunAnswer.NONE
        } catch (e: Exception) {
            RunAnswer.UNKNOWN
        }
    }

    /** Follows a run started elsewhere, or whose stream was lost, until it ends; then history has the answer. */
    private fun watchRun() {
        if (watchJob?.isActive == true && watchedTurn == turn) return
        watchJob?.cancel()
        val token = turn
        watchedTurn = token
        watchJob = scope.launch {
            var wait = FIRST_RUN_CHECK
            while (true) {
                val answer = readRun()
                if (token != turn || phase == Phase.STREAMING || phase == Phase.STOPPING) return@launch
                when (answer) {
                    RunAnswer.RUNNING -> setRunsElsewhere(true)
                    RunAnswer.NONE -> {
                        runEndedElsewhere(token)
                        return@launch
                    }
                    RunAnswer.UNKNOWN -> if (!runsElsewhere) return@launch
                }
                if (!isShown) return@launch
                delay(wait)
                wait = minOf(wait * 2, LAST_RUN_CHECK)
            }
        }
    }

    private suspend fun runEndedElsewhere(token: Int) {
        val wasRunning = runsElsewhere
        val decision = undecided
        undecided = null
        if (decision != null && decision.token == turn) {
            decide(decision.text, decision.requestId, token)
        } else if (wasRunning) {
            continueHistory(token)
        }
        if (token != turn) return
        setRunsElsewhere(false)
        if (wasRunning) onTurnEnded?.invoke(this)
    }

    private fun setRunsElsewhere(running: Boolean) {
        runsElsewhere = running
        if (!running) elsewhereRunId = null
        publish()
    }

    // Before sending

    /** Chooses who a new chat goes to; null is the workspace's Super Agent. */
    fun chooseAgent(key: String?) {
        if (!state.value.canChooseAgent || (key != null && !AgentKeys.isValid(key))) return
        agentKey = key
        if (failure?.kind == ChatFailure.Kind.AGENT_UNAVAILABLE) failure = null
        publish()
    }

    /** Stages picked files and uploads them once the person agreed that they leave the device. */
    fun attach(picked: List<PickedFile>) {
        if (isShutDown || picked.isEmpty() || !tools.supports().chatAttachments) return
        attachments.add(picked)
        if (tools.consent.isAllowed(workspaceId)) attachments.start() else ask(ConsentRequest.FILES)
    }

    fun removeFile(id: Int) = attachments.remove(id)

    fun retryFile(id: Int) {
        if (tools.consent.isAllowed(workspaceId)) attachments.retry(id) else ask(ConsentRequest.FILES)
    }

    private fun ask(request: ConsentRequest) {
        consentRequest = request
        publish()
    }

    /** The person agreed: what they were about to send goes out now. */
    fun allowConsent() {
        val request = consentRequest ?: return
        tools.consent.setAllowed(workspaceId, true)
        consentRequest = null
        publish()
        attachments.start()
        if (request == ConsentRequest.MESSAGE) send()
    }

    /** "Not now": the text stays in the composer; files that were never sent are let go. */
    fun declineConsent() {
        consentRequest = null
        attachments.removeWaiting()
        publish()
    }

    /** Puts [message] into the composer as a quote, above what is already typed. */
    fun quote(message: ChatMessage) = updateDraft(ChatQuote.into(draftText, message.content))

    /** Fills an empty composer; it never replaces what the person typed, and never sends. */
    fun useSuggestion(text: String) {
        if (draftText.isEmpty()) updateDraft(text)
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
        if (!tools.consent.isAllowed(workspaceId)) {
            ask(ConsentRequest.MESSAGE)
            return
        }
        val text = draftText.trim()
        failure = null
        draftText = ""
        start(text, attachments.take())
    }

    /** Gives a turn that did not go out back to the composer, in front of anything typed since. */
    private fun handBack(text: String, files: List<StagedFile>, mayBeUsed: Boolean) {
        if (isShutDown) return
        settleTurn(draft = joined(text))
        attachments.putBack(files, mayBeUsed)
        publish()
    }

    private fun joined(text: String) = if (draftText.isBlank()) text else "$text\n\n$draftText"

    private fun start(text: String, files: List<StagedFile>) {
        // A new chat waiting for its session key keeps its draft in the workspace's "new" slot,
        // the one slot a relaunch looks in, until `adopt` moves it under the Gateway's key.
        userMessagesBeforeTurn = transcript.messages.count {
            it.role == ChatMessage.Role.USER && it.delivery !in NOT_DELIVERED
        }
        // Kept before anything is sent, in the same write that empties the composer.
        val sent = SentTurn(text, userMessagesBeforeTurn)
        sentTurn = sent
        earlierTurn = null
        drafts.beginTurn(draftKey, sent, draftText)
        transcript.beginTurn(text, files.map { it.asAttachment() })
        turnFiles = files
        undecided = null
        phase = Phase.STREAMING
        activity = Activity.STARTING
        runId = null
        turn += 1
        val token = turn
        publish()
        streamJob = scope.launch { run(text, files, token) }
    }

    private suspend fun run(text: String, files: List<StagedFile>, token: Int) {
        val chosenAgent = agentKey.takeIf { sessionKey == null }
        val turnRequest = ChatTurn(
            message = text,
            agentKey = chosenAgent,
            sessionKey = sessionKey,
            media = files.mapNotNull { it.ref }.ifEmpty { null },
        )
        val handle = relay.openChatStream(workspaceId, turnRequest)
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
                        activity = Activity.WRITING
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
                    is ChatStreamEvent.Thinking -> show(Activity.THINKING)
                    is ChatStreamEvent.ToolCall -> show(Activity.USING_TOOLS)
                    is ChatStreamEvent.Skipped -> Unit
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
            val refusal = if (opened) null else refusalOf(e, files, chosenAgent)
            if (refusal != null) {
                // Refused before anything ran or was stored: the person has it back to change or send later.
                transcript.dropUnconfirmedTurn()
                handBack(text, if (refusal == ChatFailure.Kind.FILES_USED) emptyList() else files, mayBeUsed = false)
                end(ChatFailure(refusal, ChatFailure.Recovery.None, (e as? RelayError)?.requestId))
                if (refusal == ChatFailure.Kind.RUN_IN_PROGRESS) watchRun()
                return
            }
            end(ChatFailure.from(e, text, mayHaveLanded = opened || mayHaveReachedServer(e)))
        }
    }

    private fun show(now: Activity) {
        if (activity == now) return
        activity = now
        publish()
    }

    /** A refusal that needs a change from the person before the message can go out. */
    private fun refusalOf(error: Exception, files: List<StagedFile>, chosenAgent: String?): ChatFailure.Kind? {
        if (error !is RelayError.Server) return null
        val mayBeUsed = files.any { (it.status as? StagedFile.Status.Ready)?.mayBeUsed == true }
        return when {
            error.status == 400 && files.isNotEmpty() && (error.reason == "media_ref_invalid" || mayBeUsed) ->
                ChatFailure.Kind.FILES_USED
            error.status == 409 && error.code == "run_in_progress" -> ChatFailure.Kind.RUN_IN_PROGRESS
            chosenAgent != null && (error.status == 404 || (error.status == 403 && error.code == "forbidden")) ->
                ChatFailure.Kind.AGENT_UNAVAILABLE
            else -> null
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
        val slot = draftKey
        val sent = sentTurn
        draftKey = keyed
        if (sent == null) {
            drafts.setDraft(draftText, keyed)
        } else {
            drafts.beginTurn(keyed, sent, draftText)
            if (drafts.sentTurn(slot) == sent) drafts.endTurn(slot, drafts.draft(slot))
        }
        publish()
        onSessionStarted?.invoke(this)
    }

    private suspend fun finishTurn(token: Int) {
        settleTurn()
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
        when (outcome.recovery) {
            is ChatFailure.Recovery.Resend -> {
                transcript.markNotSent()
                sentTurn?.let {
                    val unsent = it.copy(neverLeft = true)
                    if (!isShutDown && drafts.sentTurn(draftKey) == it) drafts.beginTurn(draftKey, unsent, draftText)
                    sentTurn = unsent
                }
            }
            is ChatFailure.Recovery.Reconcile -> Unit // Kept until history decides.
            else -> settleTurn()
        }
        phase = Phase.IDLE
        streamJob = null
        publish()
        onTurnEnded?.invoke(this)
    }

    // Stop

    /** Stops this chat's reply, and only this one, also when this device is not following it. */
    fun stop() {
        val elsewhere = phase == Phase.IDLE && runsElsewhere
        if (phase != Phase.STREAMING && !elsewhere) return
        phase = Phase.STOPPING
        val key = sessionKey
        val run = if (elsewhere) elsewhereRunId else runId
        stoppedRunId = run
        // The person ended this turn; one still undecided keeps its copy until history was read.
        if (undecided == null) settleTurn()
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
            runsElsewhere = false
            elsewhereRunId = null
            val decision = undecided
            undecided = null
            if (decision != null && decision.token == turn) {
                phase = Phase.IDLE
                decide(decision.text, decision.requestId, token)
                return
            }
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
        // An unconfirmed stop leaves the run going, as far as anyone knows.
        if (runsElsewhere && !isShutDown) watchRun()
    }

    // Retry

    fun retry() {
        val current = failure ?: return
        if (phase != Phase.IDLE) return
        when (val recovery = current.recovery) {
            is ChatFailure.Recovery.Resend -> {
                if (runsElsewhere) return
                failure = null
                transcript.dropUnconfirmedTurn()
                val files = turnFiles
                turnFiles = emptyList()
                if (tools.consent.isAllowed(workspaceId)) {
                    start(recovery.text, files)
                } else {
                    // The person took their agreement back meanwhile: they decide again.
                    handBack(recovery.text, files, mayBeUsed = false)
                }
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
                scope.launch { confirmStop(key, stoppedRunId, token) }
            }
            ChatFailure.Recovery.ReloadHistory -> scope.launch {
                loadHistory()
                decideEarlierTurn()
            }
            ChatFailure.Recovery.ContinueHistory -> {
                failure = null
                publish()
                val token = turn
                scope.launch {
                    continueHistory(token)
                    decideEarlierTurn()
                }
            }
            ChatFailure.Recovery.None -> Unit
        }
    }

    /**
     * A turn of unknown outcome: the Gateway's live state decides. While a run is still going the
     * turn may not be stored yet, so the decision waits for its end. Then the whole chat is read
     * again and the turn counts as landed only if a message with its words was stored after the
     * ones known before it was sent; history shows it. Otherwise the text goes back into the
     * composer. Until the reads succeed the decision stays pending (retry reads again), so the text
     * is never lost and never offered for a second send by guesswork.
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
            settleTurn()
            publish()
            onTurnEnded?.invoke(this)
            return
        }
        val answer = readRun()
        if (token != turn || isShutDown) return
        when (answer) {
            RunAnswer.RUNNING -> {
                undecided = Undecided(text, requestId, token)
                setRunsElsewhere(true)
                watchRun()
            }
            RunAnswer.UNKNOWN -> {
                failure = ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), requestId)
                publish()
            }
            RunAnswer.NONE -> decide(text, requestId, token)
        }
    }

    /** History decides about the turn [token], once nothing runs any more. */
    private suspend fun decide(text: String, requestId: String?, token: Int) {
        val complete = loadHistory(MAXIMUM_DECIDING_PAGES)
        if (token != turn || isShutDown) return
        if (!complete) {
            failure = ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), failure?.requestId ?: requestId)
            publish()
            return
        }
        val files = turnFiles
        turnFiles = emptyList()
        if (hasLanded(text)) settleTurn() else handBack(text, files, mayBeUsed = true)
        publish()
    }

    /** Whether history holds [text] among the person's messages stored after the ones known before the turn. */
    private fun hasLanded(text: String): Boolean {
        val words = comparable(text)
        val stored = transcript.messages
            .filter { it.role == ChatMessage.Role.USER && it.delivery == ChatMessage.Delivery.STORED }
        // The Gateway shortened the chat meanwhile: only its newest message can be this turn's.
        val after = if (stored.size < userMessagesBeforeTurn) stored.takeLast(1) else stored.drop(userMessagesBeforeTurn)
        return after.any { words in comparable(it.content) }
    }

    /** The server may store other spacing than was typed; that is still the same message. */
    private fun comparable(text: String) = text.split(WHITESPACE).filter { it.isNotEmpty() }.joinToString(" ")

    fun dismissFailure() {
        // Letting go of an undecided message lets go of its copy; it stays marked in the chat.
        when (failure?.recovery) {
            is ChatFailure.Recovery.Resend, is ChatFailure.Recovery.Reconcile -> settleTurn()
            else -> Unit
        }
        failure = null
        publish()
    }

    /** Ends this conversation's work (workspace switch, sign-out). The relay aborts a run whose client went away. */
    fun shutdown() {
        isShutDown = true
        turn += 1
        streamJob?.cancel()
        streamJob = null
        watchJob?.cancel()
        runsElsewhere = false
        undecided = null
        consentRequest = null
        turnFiles = emptyList()
        attachments.clear()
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

        /** A turn's outcome is decided on the whole chat only, so that read goes further. */
        const val MAXIMUM_DECIDING_PAGES = 200

        /** A run followed by status is read again after this long; each wait is twice the last, up to the cap. */
        val FIRST_RUN_CHECK: Duration = 5.seconds
        val LAST_RUN_CHECK: Duration = 30.seconds

        /** The chat has no status for this member: signed out, not allowed, or not known to this Gateway. */
        private val STATUS_REFUSALS = setOf(401, 403, 404)
        private val NOT_DELIVERED = setOf(ChatMessage.Delivery.NOT_CONFIRMED, ChatMessage.Delivery.NOT_SENT)
        private val WHITESPACE = Regex("\\s+")
    }
}
