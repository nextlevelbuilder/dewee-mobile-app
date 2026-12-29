package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.ArrivedTurns
import com.nextlevelbuilder.dewee.core.ChatDraftStore
import com.nextlevelbuilder.dewee.core.ChatHistoryPage
import com.nextlevelbuilder.dewee.core.ChatMessage
import com.nextlevelbuilder.dewee.core.ChatSessionStatus
import com.nextlevelbuilder.dewee.core.ChatStreamEvent
import com.nextlevelbuilder.dewee.core.ChatTranscript
import com.nextlevelbuilder.dewee.core.SentTurn
import com.nextlevelbuilder.dewee.core.SessionLastRun
import com.nextlevelbuilder.dewee.core.SetupContinuation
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
 * Every message sent is kept in [drafts] until its outcome is known, also while later ones are sent,
 * so a relaunch or a workspace switch meanwhile loses nothing. Each is decided by itself: history
 * shows the ones that arrived, and the others go back to the person, into the composer if it is empty
 * and into [State.returned] otherwise. None is ever sent again by itself.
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
    /** The local id of a new chat whose text was kept from an earlier run; null starts a fresh one. */
    localId: String? = null,
) {
    enum class Phase { IDLE, LOADING_HISTORY, STREAMING, STOPPING }

    /** What the reply is doing before its words arrive. */
    enum class Activity { STARTING, THINKING, USING_TOOLS, WRITING }

    /** What the person was about to send when they had not agreed yet. */
    enum class ConsentRequest { MESSAGE, FILES, ANSWER }

    /** A message the person has back, beside a composer that holds something else. */
    data class ReturnedMessage(
        val id: String,
        val text: String,
        /** Its chat was never named, so it can't be looked up: it may be in the chat list. */
        val mayHaveArrived: Boolean,
    )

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
        /** Messages that did not arrive and wait here for the person, oldest first. */
        val returned: List<ReturnedMessage> = emptyList(),
        /** As many messages as a chat keeps wait for their outcome or for the person; none is dropped for a new one. */
        val keepsTooMany: Boolean = false,
        /** How the run this chat was following ended, when the server said so after it was out of sight. */
        val runEnd: SessionLastRun? = null,
    ) {
        /** Sending waits for the chat's history, so the outcome of a dropped turn can be decided. */
        val canSend: Boolean
            get() = phase == Phase.IDLE && historyLoaded && !runsElsewhere && !earlierTurnOpen && !keepsTooMany &&
                draft.isNotBlank() &&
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
    val id: String = sessionKey ?: localId ?: "${ChatDraftStore.NEW_CHAT_PREFIX}${UUID.randomUUID()}"

    var sessionKey: String? = sessionKey
        private set
    private var title = title
    private var transcript = ChatTranscript()
    private var phase = Phase.IDLE
    private var failure: ChatFailure? = null
    private var historyLoaded = sessionKey == null

    /** A new chat keeps its text under its own local id, so no two of them write over each other. */
    private var draftKey = ChatDraftStore.key(workspaceId, id)
    private var draftText = drafts.draft(draftKey)
    private var runId: String? = null
    private var streamJob: Job? = null

    /** Who a new chat goes to; a named one keeps the agent its session key names. */
    private var agentKey: String? = if (sessionKey == null) drafts.agent(draftKey) else null
    private var consentRequest: ConsentRequest? = null
    private var activity = Activity.STARTING

    private val attachments = ChatAttachments(scope, { tools.files.uploadChatFile(workspaceId, it) }, ::publish)

    /** The files each kept message named, by its id. They live in memory only, as their references do. */
    private val turnFiles = mutableMapOf<String, TurnFiles>()

    private class TurnFiles(val files: List<StagedFile>, val mayBeUsed: Boolean)

    /** One history read of the whole chat at a time; a second one waits and then reads afresh. */
    private val wholeRead = Mutex()

    private var runsElsewhere = false
    private var elsewhereRunId: String? = null

    /** The run followed here whose end this device has not seen; only its `last_run` counts. */
    private var followedRunId: String? = null
    private var runEnd: SessionLastRun? = null

    /** The turn under way hands a card's answer to the agent and has no message of the person's. */
    private var isHandOver = false

    /** A card's answer that waits for the person to agree to what leaves the device. */
    private var pendingAnswer: (() -> Unit)? = null

    /** The setup cards of this chat. */
    val setup = ChatSetup(workspaceId, tools.setup, scope, { this.sessionKey }, ::handOver)

    /** The request id of the last run read that failed. */
    private var runReadRequestId: String? = null
    private var watchJob: Job? = null
    private var watchedTurn = 0

    /** The server has no run status for this chat, or not for this member; asking again is no use. */
    private var statusRefused = false

    /** The request to name if the kept messages can't be decided once the run on the Gateway ended. */
    private var undecidedRequestId: String? = null

    /** Whether the person is looking at this chat; a run elsewhere is only polled while they are. */
    private var isShown = false

    /** Set by [shutdown]: the conversation is over, so nothing it does may write a draft again. */
    private var isShutDown = false

    /**
     * Counts turns. A run, and the history read after it, act only while their turn is still the
     * latest, so a superseded run can never end, mark or trim a newer turn.
     */
    private var turn = 0

    /** This chat's messages as [drafts] keeps them, in the order they were sent. */
    private var turns: List<SentTurn> = emptyList()

    /** Every id [turns] ever held: what this conversation may change under its key. */
    private val ownTurns = mutableSetOf<String>()

    /** The message of the latest turn, while it is kept. */
    private var currentTurnId: String? = null

    /** The message in [transcript] that shows a kept one. */
    private val bubbles = mutableMapOf<String, String>()

    /** An earlier run of the app left messages undecided; nothing is sent before they are decided. */
    private var waitsForEarlierTurns = false

    /** The composer text as [drafts] last got it from here. */
    private var savedDraft = draftText

    /** The run the person last asked to stop, so asking again can't stop a newer one. */
    private var stoppedRunId: String? = null

    init {
        resumeSentTurns()
    }

    private val mutableState = MutableStateFlow(snapshot())
    val state: StateFlow<State> = mutableState.asStateFlow()

    /** Called once a new chat receives its session key, so the list can show it. */
    var onSessionStarted: ((ChatConversation) -> Unit)? = null

    /** Called with a new chat's key before anything of the chat is kept under it. */
    var onSessionNaming: ((String) -> Unit)? = null

    /** Called when a reply finished or stopped, so the list can refresh titles and times. */
    var onTurnEnded: ((ChatConversation) -> Unit)? = null

    /** Called whenever [State.isRunning] may have changed, so the list can show who is replying. */
    var onRunningChanged: (() -> Unit)? = null

    val isRunning: Boolean get() = phase == Phase.STREAMING || phase == Phase.STOPPING || runsElsewhere

    /** True for a new chat nothing was sent from yet. */
    val isUnstartedNewChat: Boolean get() = sessionKey == null && transcript.messages.isEmpty() && !isRunning

    /** True for a new chat that holds a message, typed text or files: it is in no list, so they are nowhere else. */
    val isNewChatWithUnsentWork: Boolean
        get() = sessionKey == null && !isRunning && (turns.isNotEmpty() || draftText.isNotBlank() || attachments.files.isNotEmpty())

    private fun snapshot() = State(
        sessionKey, title, transcript.messages, phase, failure, historyLoaded, draftText,
        agentKey, attachments.files, attachments.leftOut, consentRequest, runsElsewhere, activity,
        earlierTurnOpen = waitsForEarlierTurns,
        returned = returnedTurns().map { ReturnedMessage(it.id, it.text, mayHaveArrived = !it.neverLeft) },
        keepsTooMany = turns.size >= MAXIMUM_KEPT_MESSAGES,
        runEnd = runEnd,
    )

    private fun publish() {
        val wasRunning = mutableState.value.isRunning
        mutableState.value = snapshot()
        if (wasRunning != isRunning) onRunningChanged?.invoke()
    }

    // Messages kept until their outcome is known

    private val undecidedTurns: List<SentTurn> get() = turns.filter { it.isUndecided }

    /** What the person has back outside the composer; the failure banner speaks for the latest turn itself. */
    private fun returnedTurns() = turns.filter {
        val isLatest = it.id == currentTurnId
        (it.neverLeft && !(isLatest && failure?.recovery is ChatFailure.Recovery.Resend)) || (it.unnamed && !it.neverLeft && !isLatest)
    }

    /** Takes over what an earlier run of the app, or another workspace visit, left open. */
    private fun resumeSentTurns() {
        turns = drafts.claimTurns(draftKey).map { if (sessionKey == null && !it.neverLeft) it.copy(unnamed = true) else it }
        ownTurns += turns.map { it.id }
        turns.filter { it.neverLeft }.forEach { giveBack(it.id) }
        if (sessionKey == null) {
            turns.lastOrNull { it.unnamed }?.let {
                // Its chat was never named, so it can't be read back; the words stay readable here.
                currentTurnId = it.id
                showUnconfirmed(it)
                failure = ChatFailure(ChatFailure.Kind.CHECK_CHATS, ChatFailure.Recovery.None, null)
            }
        }
        waitsForEarlierTurns = undecidedTurns.isNotEmpty()
    }

    private fun saveTurns() {
        if (isShutDown) return
        ownTurns += turns.map { it.id }
        // The same chat may be open a second time, from the list: only an own change is written.
        drafts.saveTurns(draftKey, ownTurns, turns, draftText.takeIf { it != savedDraft })
        savedDraft = draftText
    }

    private fun changeTurn(id: String, change: (SentTurn) -> SentTurn) {
        turns = turns.map { if (it.id == id) change(it) else it }
    }

    /**
     * The message needs no decision any more: it arrived, or the person let it go. While others are
     * undecided it is kept as settled, so its stored message is not taken for one of theirs.
     */
    private fun settle(id: String?) {
        if (id == null || isShutDown) return
        changeTurn(id) { it.copy(settled = true) }
        turns = turns.filterNot { it.id == id && (it.neverLeft || it.unnamed) }
        forgetSettled()
        turnFiles.remove(id)
        if (id == currentTurnId) currentTurnId = null
        saveTurns()
    }

    private fun forgetSettled() {
        if (undecidedTurns.isEmpty()) turns = turns.filterNot { it.settled }
    }

    /** The message did not arrive: it goes into an empty composer, or waits beside a used one. */
    private fun giveBack(id: String, mayBeUsed: Boolean = false) {
        if (isShutDown) return
        val turn = turns.firstOrNull { it.id == id } ?: return
        dropBubble(id)
        if (id == currentTurnId) currentTurnId = null
        val files = turnFiles.remove(id)?.files.orEmpty()
        // The same chat may be open a second time, from the list; what is typed there is not written over.
        if (draftText.isBlank() && attachments.files.isEmpty() && drafts.draft(draftKey).isBlank()) {
            turns = turns - turn
            draftText = turn.text
        } else {
            changeTurn(id) { it.copy(neverLeft = true) }
            if (files.isNotEmpty()) turnFiles[id] = TurnFiles(files, mayBeUsed)
        }
        forgetSettled()
        saveTurns()
        if (turns.none { it.id == id } && files.isNotEmpty()) attachments.putBack(files, mayBeUsed)
    }

    /**
     * The person closed the notice about the latest message or stopped its unnamed chat. What history
     * can't decide is theirs again; an undecided one stays marked in the chat until history was read.
     */
    private fun handOverLatest() {
        val latest = turns.firstOrNull { it.id == currentTurnId } ?: return
        if (latest.neverLeft) {
            giveBack(latest.id)
        } else if (latest.unnamed) {
            dropBubble(latest.id)
            currentTurnId = null
        }
    }

    /** Puts a returned message into the composer, in front of what is typed there. It never sends. */
    fun useReturned(id: String) {
        val turn = returnedTurns().firstOrNull { it.id == id } ?: return
        if (isShutDown) return
        turns = turns - turn
        draftText = if (draftText.isBlank()) turn.text else "${turn.text}\n\n$draftText"
        saveTurns()
        turnFiles.remove(id)?.let { attachments.putBack(it.files, it.mayBeUsed || !turn.neverLeft) }
        publish()
    }

    /** The person does not need a returned message any more. */
    fun discardReturned(id: String) {
        if (returnedTurns().none { it.id == id }) return
        settle(id)
        publish()
    }

    private fun showUnconfirmed(turn: SentTurn) {
        bubbles[turn.id] = transcript.beginTurn(turn.text, turnFiles[turn.id]?.files.orEmpty().map { it.asAttachment() })
        transcript.endTurn(stopped = false)
        if (turn.neverLeft) bubbles[turn.id]?.let(transcript::markNotSent)
    }

    private fun dropBubble(id: String) {
        bubbles.remove(id)?.let(transcript::dropUnconfirmedTurn)
    }

    /** Reading history takes local messages away; the ones still waiting are shown again. */
    private fun showWaiting() {
        turns.filter { it.isUndecided || (it.id == currentTurnId && failure?.recovery is ChatFailure.Recovery.Resend) }
            .filterNot { turn -> bubbles[turn.id]?.let(transcript::showsUnconfirmed) == true }
            .forEach(::showUnconfirmed)
    }

    private fun arrivedTurns(): Set<String> = ArrivedTurns.among(
        transcript.messages
            .filter { it.role == ChatMessage.Role.USER && it.delivery == ChatMessage.Delivery.STORED }
            .map { it.content },
        turns.filter { it.isUndecided || it.settled },
    )

    /** Decides what is still open once the whole chat has been read. */
    private suspend fun decideOpenTurns() {
        if (undecidedTurns.isEmpty() || !historyLoaded || phase != Phase.IDLE || isShutDown) return
        val arrived = arrivedTurns()
        if (undecidedTurns.all { it.id in arrived }) {
            settleFromHistory()
            publish()
            return
        }
        showWaiting()
        publish()
        reconcile(null, turn)
    }

    /** Each undecided message by itself: history holds it, or the person gets it back. */
    private fun settleFromHistory() {
        val arrived = arrivedTurns()
        undecidedTurns.forEach { if (it.id in arrived) settle(it.id) else giveBack(it.id, mayBeUsed = true) }
        waitsForEarlierTurns = false
        if (failure?.recovery is ChatFailure.Recovery.Reconcile) failure = null
    }

    private fun failUndecided(requestId: String?) {
        showWaiting()
        val latest = undecidedTurns.lastOrNull() ?: return
        failure = ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(latest.text), requestId)
        // The banner spoke for a message that never left; that one is shown as returned from now on.
        turns.firstOrNull { it.id == currentTurnId && it.neverLeft }?.let { dropBubble(it.id) }
        publish()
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
            bubbles.clear()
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
        setup.onShown()
        catchUp()
    }

    fun onHidden() {
        isShown = false
        setup.onHidden()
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
                    decideOpenTurns()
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
        runReadRequestId = null
        return try {
            val status = tools.files.sessionStatus(workspaceId, key)
            elsewhereRunId = status.runId
            follow(status)
            if (status.running) RunAnswer.RUNNING else RunAnswer.NONE
        } catch (e: CancellationException) {
            throw e
        } catch (e: RelayError.Server) {
            runReadRequestId = e.requestId
            if (e.status !in STATUS_REFUSALS) return RunAnswer.UNKNOWN
            statusRefused = true
            RunAnswer.NONE
        } catch (e: Exception) {
            runReadRequestId = (e as? RelayError)?.requestId
            RunAnswer.UNKNOWN
        }
    }

    /** A run seen going is followed; once it is over, `last_run` with the same id says how it ended. */
    private fun follow(status: ChatSessionStatus) {
        if (status.running) {
            status.runId?.takeIf { it.isNotEmpty() }?.let { followedRunId = it }
            runEnd = null
            return
        }
        val last = status.lastRun ?: return
        if (!tools.supports().sessionLastRun || last.runId != followedRunId) return
        followedRunId = null
        // A stop the person asked for here needs no telling.
        if (last.outcome == SessionLastRun.Outcome.CANCELLED && last.runId == stoppedRunId) return
        runEnd = last
        publish()
    }

    fun dismissRunEnd() {
        runEnd = null
        publish()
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
                    RunAnswer.RUNNING -> {
                        // Another run is going by now, so the one that was to be stopped is over.
                        val another = stoppedRunId != null && elsewhereRunId != null && elsewhereRunId != stoppedRunId
                        if (another && failure?.recovery == ChatFailure.Recovery.StopAgain) failure = null
                        setRunsElsewhere(true)
                    }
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
        if (undecidedTurns.isNotEmpty()) {
            decide(undecidedRequestId, token)
        } else if (wasRunning) {
            continueHistory(token)
        }
        if (token != turn) return
        setRunsElsewhere(false)
        if (wasRunning) {
            onTurnEnded?.invoke(this)
            setup.onIdle()
        }
    }

    private fun setRunsElsewhere(running: Boolean) {
        runsElsewhere = running
        if (!running) elsewhereRunId = null
        publish()
    }

    // Before sending

    /** Chooses who a new chat goes to; null is the workspace's Super Agent. */
    fun chooseAgent(key: String?) {
        if (isShutDown || !state.value.canChooseAgent || (key != null && !AgentKeys.isValid(key))) return
        agentKey = key
        drafts.setAgent(key, draftKey)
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
        if (request == ConsentRequest.ANSWER) pendingAnswer?.invoke()
        pendingAnswer = null
    }

    /** "Not now": the text stays in the composer; files that were never sent are let go. */
    fun declineConsent() {
        consentRequest = null
        pendingAnswer = null
        attachments.removeWaiting()
        publish()
    }

    /** Runs [answer], which sends a card's answer, once the person agreed that it leaves the device. */
    fun whenAllowed(answer: () -> Unit) {
        if (isShutDown) return
        if (tools.consent.isAllowed(workspaceId)) return answer()
        pendingAnswer = answer
        ask(ConsentRequest.ANSWER)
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
        savedDraft = text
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
        // A message the banner spoke for stays with the person, beside the composer.
        turns.firstOrNull { it.id == currentTurnId && !it.isUndecided }?.let { dropBubble(it.id) }
        failure = null
        draftText = ""
        start(text, attachments.take())
    }

    /** Starts the turn that hands a card's answer to the agent; false while this chat is busy. */
    private fun handOver(next: SetupContinuation): Boolean {
        val free = !isShutDown && next.sessionKey == sessionKey && phase == Phase.IDLE && historyLoaded &&
            !runsElsewhere && !waitsForEarlierTurns
        if (!free || !tools.consent.isAllowed(workspaceId)) return false
        turns.firstOrNull { it.id == currentTurnId && !it.isUndecided }?.let { dropBubble(it.id) }
        currentTurnId = null
        undecidedRequestId = null
        failure = null
        runEnd = null
        isHandOver = true
        transcript.beginReply()
        phase = Phase.STREAMING
        activity = Activity.STARTING
        runId = null
        followedRunId = null
        turn += 1
        val token = turn
        publish()
        streamJob = scope.launch { runHandOver(next, token) }
        return true
    }

    private suspend fun runHandOver(next: SetupContinuation, token: Int) {
        val request = ChatTurn(sessionKey = next.sessionKey, agentKey = next.agentKey, setupActionId = next.actionId)
        val handle = relay.openChatStream(workspaceId, request)
        var opened = false
        fun broken() {
            transcript.endTurn(stopped = false, confirmed = true)
            endHandOver(ChatFailure(ChatFailure.Kind.HAND_OVER_UNFINISHED, ChatFailure.Recovery.None, handle.requestId))
            // The agent may still be replying: the live state says so, and then history has the reply.
            watchRun()
        }
        try {
            handle.events.collect { event ->
                opened = true
                if (token != turn) return@collect
                when (event) {
                    is ChatStreamEvent.Started -> {
                        runId = event.runId
                        followedRunId = event.runId
                    }
                    is ChatStreamEvent.Delta -> {
                        activity = Activity.WRITING
                        transcript.apply(event)
                        publish()
                    }
                    is ChatStreamEvent.Completed -> {
                        transcript.apply(event)
                        isHandOver = false
                        followedRunId = null
                        setup.handOverEnded()
                        finishTurn(token)
                    }
                    is ChatStreamEvent.Failed -> {
                        transcript.endTurn(stopped = false, confirmed = true)
                        followedRunId = null
                        endHandOver(ChatFailure(ChatFailure.Kind.HAND_OVER_UNFINISHED, ChatFailure.Recovery.None, handle.requestId))
                    }
                    ChatStreamEvent.Stopped -> {
                        transcript.endTurn(stopped = true)
                        followedRunId = null
                        endHandOver(ChatFailure(ChatFailure.Kind.ACCESS_ENDED, ChatFailure.Recovery.None, handle.requestId))
                    }
                    is ChatStreamEvent.Violation -> broken()
                    is ChatStreamEvent.Thinking -> show(Activity.THINKING)
                    is ChatStreamEvent.ToolCall -> {
                        show(Activity.USING_TOOLS)
                        if (event.uiAction != null) setup.onStreamedCard()
                    }
                    is ChatStreamEvent.Skipped -> Unit
                }
            }
            if (token == turn && phase == Phase.STREAMING) broken()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token != turn) return
            if (opened) return broken()
            refusedHandOver(e)
        }
    }

    /** The turn was refused, or never left: nothing is sent again here, and the card says what is left. */
    private suspend fun refusedHandOver(error: Exception) {
        transcript.endTurn(stopped = false, confirmed = true)
        val server = error as? RelayError.Server
        val requestId = (error as? RelayError)?.requestId
        when {
            server?.status == 409 && server.reason == "continuation_sent" -> {
                endHandOver(null)
                continueHistory(turn)
            }
            server?.status == 409 && server.reason == "continuation_in_progress" ->
                endHandOver(null, after = IN_PROGRESS_RECHECK)
            server?.status == 409 && server.reason == "action_closed" -> endHandOver(null)
            server?.status == 409 && server.code == "run_in_progress" -> {
                endHandOver(ChatFailure(ChatFailure.Kind.HAND_OVER_BUSY, ChatFailure.Recovery.None, requestId))
                watchRun()
            }
            else -> {
                endHandOver(ChatFailure(ChatFailure.Kind.HAND_OVER_UNFINISHED, ChatFailure.Recovery.None, requestId))
                if (mayHaveReachedServer(error)) watchRun()
            }
        }
    }

    private fun endHandOver(outcome: ChatFailure?, after: Duration = Duration.ZERO) {
        isHandOver = false
        failure = outcome
        phase = Phase.IDLE
        streamJob = null
        publish()
        setup.handOverEnded(after)
        onTurnEnded?.invoke(this)
    }

    private fun start(text: String, files: List<StagedFile>) {
        // A new chat waiting for its session key keeps its text under its local id, where a relaunch
        // finds it, until `adopt` moves it under the Gateway's key.
        val before = if (sessionKey == null) 0 else transcript.messages.count {
            it.role == ChatMessage.Role.USER && it.delivery !in NOT_DELIVERED
        }
        // Kept before anything is sent, in the same write that empties the composer.
        val sent = SentTurn(text, before, unnamed = sessionKey == null, id = UUID.randomUUID().toString())
        turns = turns + sent
        currentTurnId = sent.id
        undecidedRequestId = null
        saveTurns()
        bubbles[sent.id] = transcript.beginTurn(text, files.map { it.asAttachment() })
        turnFiles[sent.id] = TurnFiles(files, mayBeUsed = false)
        phase = Phase.STREAMING
        activity = Activity.STARTING
        runId = null
        runEnd = null
        followedRunId = null
        isHandOver = false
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
                        followedRunId = event.runId
                        if (sessionKey == null) adopt(event.sessionKey)
                    }
                    is ChatStreamEvent.Delta -> {
                        activity = Activity.WRITING
                        transcript.apply(event)
                        publish()
                    }
                    is ChatStreamEvent.Completed -> {
                        transcript.apply(event)
                        followedRunId = null
                        finishTurn(token)
                    }
                    is ChatStreamEvent.Failed -> {
                        transcript.endTurn(stopped = false)
                        followedRunId = null
                        end(ChatFailure.from(event, text, handle.requestId), mayHaveLanded = event.turnAccepted)
                    }
                    ChatStreamEvent.Stopped -> {
                        transcript.endTurn(stopped = true, confirmed = false)
                        end(ChatFailure(ChatFailure.Kind.ACCESS_ENDED, ChatFailure.Recovery.None, handle.requestId), mayHaveLanded = true)
                    }
                    is ChatStreamEvent.Violation -> {
                        transcript.endTurn(stopped = false)
                        end(ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), handle.requestId), mayHaveLanded = true)
                    }
                    is ChatStreamEvent.Thinking -> show(Activity.THINKING)
                    is ChatStreamEvent.ToolCall -> {
                        show(Activity.USING_TOOLS)
                        // A streamed card is never answered; it only says the list has a new one.
                        if (event.uiAction != null) setup.onStreamedCard()
                    }
                    is ChatStreamEvent.Skipped -> Unit
                }
            }
            if (token == turn && phase == Phase.STREAMING) {
                // The events ended without a terminal frame the client could read.
                transcript.endTurn(stopped = false)
                end(ChatFailure(ChatFailure.Kind.UNKNOWN_OUTCOME, ChatFailure.Recovery.Reconcile(text), handle.requestId), mayHaveLanded = true)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token != turn) return
            transcript.endTurn(stopped = false)
            val refusal = if (opened) null else refusalOf(e, files, chosenAgent)
            if (refusal != null) {
                // Refused before anything ran or was stored: the person has it back to change or send later.
                if (refusal == ChatFailure.Kind.FILES_USED) currentTurnId?.let(turnFiles::remove)
                end(ChatFailure(refusal, ChatFailure.Recovery.None, (e as? RelayError)?.requestId), mayHaveLanded = false)
                if (refusal == ChatFailure.Kind.RUN_IN_PROGRESS) watchRun()
                return
            }
            val mayHaveLanded = opened || mayHaveReachedServer(e)
            end(ChatFailure.from(e, text, mayHaveLanded), mayHaveLanded)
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
        onSessionNaming?.invoke(key)
        sessionKey = key
        currentTurnId?.let { id -> changeTurn(id) { it.copy(unnamed = false) } }
        saveTurns()
        val slot = draftKey
        draftKey = ChatDraftStore.key(workspaceId, key)
        drafts.moveDraft(slot, draftKey)
        // What was kept under that key already belongs to this chat too.
        turns = drafts.claimTurns(draftKey) + turns
        ownTurns += turns.map { it.id }
        draftText = drafts.draft(draftKey)
        savedDraft = draftText
        publish()
        onSessionStarted?.invoke(this)
    }

    private suspend fun finishTurn(token: Int) {
        settle(currentTurnId)
        phase = Phase.IDLE
        streamJob = null
        publish()
        onTurnEnded?.invoke(this)
        setup.onIdle()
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
        if (token == turn) decideOpenTurns()
    }

    /** The turn ended without an answer. A message that [mayHaveLanded] is kept until history decides. */
    private fun end(outcome: ChatFailure, mayHaveLanded: Boolean) {
        failure = outcome
        currentTurnId?.let { id ->
            if (outcome.recovery is ChatFailure.Recovery.Resend) {
                bubbles[id]?.let(transcript::markNotSent)
                changeTurn(id) { it.copy(neverLeft = true) }
                saveTurns()
            } else if (!mayHaveLanded && outcome.recovery !is ChatFailure.Recovery.Reconcile) {
                giveBack(id)
            }
        }
        phase = Phase.IDLE
        streamJob = null
        publish()
        onTurnEnded?.invoke(this)
        setup.onIdle()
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
        val token = turn
        streamJob?.cancel()
        streamJob = null
        if (!elsewhere) {
            // It may have been stopped before the chat had it, so its copy stays until history was read.
            // A hand-over has no message of the person's that could be in doubt.
            transcript.endTurn(stopped = true, confirmed = isHandOver)
            if (isHandOver) {
                isHandOver = false
                setup.handOverEnded()
            }
            // A chat that was never named has no history to read.
            if (key == null) handOverLatest()
        }
        publish()
        scope.launch { confirmStop(key, run, token) }
    }

    private suspend fun confirmStop(key: String?, run: String?, token: Int) {
        var isStopped = false
        try {
            // A new chat stopped before `chat.started` has no session or run to name, so only its
            // stream is closed. The server may still finish that reply; the chat is then in the list.
            if (key == null) return
            if (run == null) {
                // The reply had no id yet. Only its stream was closed, as an abort that names no
                // run would stop whatever runs by now. So only the live state is read, and a run that
                // is going is shown with its own Stop, which names it.
                val answer = readRun()
                if (isShutDown) return
                if (answer != RunAnswer.UNKNOWN) runsElsewhere = answer == RunAnswer.RUNNING
                if (answer == RunAnswer.UNKNOWN || (runsElsewhere && elsewhereRunId == null)) {
                    failure = ChatFailure(ChatFailure.Kind.STOP_UNCONFIRMED, ChatFailure.Recovery.StopAgain, runReadRequestId)
                }
                if (answer != RunAnswer.NONE) return
            } else {
                relay.chatAbort(workspaceId, ChatAbortRequest(key, run))
                runsElsewhere = false
            }
            elsewhereRunId = null
            try {
                followHistory(token)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // The stop is confirmed; the stopped reply stays as shown.
            }
            isStopped = true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = ChatFailure(ChatFailure.Kind.STOP_UNCONFIRMED, ChatFailure.Recovery.StopAgain, (e as? RelayError)?.requestId)
        } finally {
            phase = Phase.IDLE
            publish()
            onTurnEnded?.invoke(this)
            // An unconfirmed stop leaves the run going, as far as anyone knows.
            if (runsElsewhere && !isShutDown) watchRun()
        }
        // The person can write on from here, so nothing after this may touch the phase of a newer turn.
        if (isStopped && token == turn) decideOpenTurns()
    }

    // Retry

    fun retry() {
        val current = failure ?: return
        if (phase != Phase.IDLE) return
        when (current.recovery) {
            is ChatFailure.Recovery.Resend -> {
                if (runsElsewhere) return
                failure = null
                val unsent = turns.firstOrNull { it.id == currentTurnId } ?: return publish()
                if (tools.consent.isAllowed(workspaceId)) {
                    dropBubble(unsent.id)
                    // The new turn takes its place in one write.
                    turns = turns - unsent
                    start(unsent.text, turnFiles.remove(unsent.id)?.files.orEmpty())
                } else {
                    // The person took their agreement back meanwhile: they decide again.
                    giveBack(unsent.id)
                    publish()
                }
            }
            is ChatFailure.Recovery.Reconcile -> {
                failure = null
                publish()
                val token = turn
                scope.launch { reconcile(current.requestId, token) }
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
                decideOpenTurns()
            }
            ChatFailure.Recovery.ContinueHistory -> {
                failure = null
                publish()
                val token = turn
                scope.launch {
                    continueHistory(token)
                    decideOpenTurns()
                }
            }
            ChatFailure.Recovery.None -> Unit
        }
    }

    /**
     * Messages of unknown outcome: the Gateway's live state decides. While a run is still going they
     * may not be stored yet, so the decision waits for its end. Then the whole chat is read again and
     * a message counts as arrived only if one with its words was stored after the ones known before
     * it was sent; history shows it. Otherwise its text goes back to the person. Until the reads
     * succeed the decision stays pending (retry reads again), so the text is never lost and never
     * offered for a second send by guesswork.
     *
     * A new chat that never learned its session key cannot be read back: it may already be in the
     * chat list, so the person is sent there instead of being invited to send it twice.
     *
     * The decision belongs to turn [token]. A send that starts before or during the read (the
     * composer is open while the check runs) makes the transcript and the message count describe
     * the new turn, so the check is dropped rather than deciding on them.
     */
    private suspend fun reconcile(requestId: String?, token: Int) {
        if (token != turn) return
        if (sessionKey == null) {
            failure = ChatFailure(ChatFailure.Kind.CHECK_CHATS, ChatFailure.Recovery.None, requestId)
            publish()
            onTurnEnded?.invoke(this)
            return
        }
        val answer = readRun()
        if (token != turn || isShutDown) return
        when (answer) {
            RunAnswer.RUNNING -> {
                undecidedRequestId = requestId
                setRunsElsewhere(true)
                watchRun()
            }
            RunAnswer.UNKNOWN -> failUndecided(requestId)
            RunAnswer.NONE -> decide(requestId, token)
        }
    }

    /** History decides about the undecided messages as of turn [token], once nothing runs any more. */
    private suspend fun decide(requestId: String?, token: Int) {
        val complete = loadHistory(MAXIMUM_DECIDING_PAGES)
        if (token != turn || isShutDown) return
        if (!complete) {
            failUndecided(failure?.requestId ?: requestId)
            return
        }
        settleFromHistory()
        showWaiting()
        publish()
    }

    fun dismissFailure() {
        val closed = failure?.recovery ?: return
        failure = null
        handOverLatest()
        // The person writes on; what is undecided stays marked in the chat until history is read next.
        if (closed is ChatFailure.Recovery.Reconcile) waitsForEarlierTurns = false
        publish()
        // The notice was about the message sent last; those before it are looked up now.
        val looksUp = closed is ChatFailure.Recovery.Resend || closed == ChatFailure.Recovery.None
        if (looksUp && undecidedTurns.isNotEmpty() && phase == Phase.IDLE) scope.launch { decideOpenTurns() }
    }

    /** Ends this conversation's work (workspace switch, sign-out). The server may still finish a reply. */
    fun shutdown() {
        isShutDown = true
        turn += 1
        streamJob?.cancel()
        streamJob = null
        watchJob?.cancel()
        runsElsewhere = false
        consentRequest = null
        turnFiles.clear()
        drafts.releaseTurns(ownTurns)
        setup.shutdown()
        pendingAnswer = null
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

        /**
         * How many sent messages a chat keeps at most. With so many waiting the composer still takes
         * text, but nothing is sent until one of them is decided, used or removed.
         */
        const val MAXIMUM_KEPT_MESSAGES = 20

        /** A run followed by status is read again after this long; each wait is twice the last, up to the cap. */
        val FIRST_RUN_CHECK: Duration = 5.seconds
        val LAST_RUN_CHECK: Duration = 30.seconds

        /** Another request is sending a card's answer; the list is read again after this long. */
        val IN_PROGRESS_RECHECK: Duration = 3.seconds

        /** The chat has no status for this member: signed out, not allowed, or not known to this Gateway. */
        private val STATUS_REFUSALS = setOf(401, 403, 404)
        private val NOT_DELIVERED = setOf(ChatMessage.Delivery.NOT_CONFIRMED, ChatMessage.Delivery.NOT_SENT)
    }
}
