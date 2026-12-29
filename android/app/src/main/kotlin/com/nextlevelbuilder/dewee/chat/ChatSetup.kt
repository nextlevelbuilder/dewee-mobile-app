package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.SetupAction
import com.nextlevelbuilder.dewee.core.SetupAsk
import com.nextlevelbuilder.dewee.core.SetupRespondRequest
import com.nextlevelbuilder.dewee.core.SetupContinuation
import com.nextlevelbuilder.dewee.core.SetupResponse
import com.nextlevelbuilder.dewee.network.ChatUpload
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.network.SetupActionsRelay
import java.time.Instant
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Whether setup cards can be read and answered in this workspace. */
enum class SetupAccess {
    /** The server or the workspace does not offer them: nothing is shown. */
    OFF,

    /** Only this sign-in lacks them; signing in again adds them. */
    SIGN_IN,

    ON,
}

/** How this chat reaches setup cards; [isManager] is an owner or admin, who may answer any card. */
class SetupTools(
    val relay: SetupActionsRelay,
    val access: () -> SetupAccess,
    val isManager: () -> Boolean,
    /** The only origin a console link may point to; null when the server names none. */
    val consoleOrigin: () -> String?,
    /** Uploads a file for an upload card; null where the server takes no attachments. */
    val upload: suspend (ChatUpload) -> ChatMediaRef,
    val canUpload: () -> Boolean,
)

/**
 * The setup cards of one chat, as the workspace lists them, and answering them.
 *
 * The list is the one truth: it is read when the chat is shown, when a reply ends or shows a card,
 * after every answer, and again while a card waits. An answer is sent once per press and never on
 * its own again. When its outcome is unknown the list is read before the person decides.
 *
 * A taken answer reaches the agent through a turn of its own ([SetupContinuation]), which
 * [handOver] starts. It is offered again only while the list says the continuation is owed.
 */
class ChatSetup(
    private val workspaceId: String,
    private val tools: SetupTools?,
    private val scope: CoroutineScope,
    private val sessionKey: () -> String?,
    /** Starts the hand-over turn now; false while the chat is busy. */
    private val handOver: (SetupContinuation) -> Boolean,
    private val now: () -> Instant = Instant::now,
) {
    enum class Problem {
        /** The card changed or was answered elsewhere. */
        CHANGED,
        FORBIDDEN,
        SCOPE,
        GONE,
        OFF,
        LIMITED,
        OFFLINE,
        REFUSED,

        /** Whether the answer was taken is not known and the card, read since, is still open. */
        UNKNOWN,

        /** Not known, and the card could not be read since. */
        UNVERIFIED,
    }

    sealed interface Answer {
        data object Sending : Answer

        data class Failed(val problem: Problem, val requestId: String?) : Answer

        /** A card that needs a secret; [url] is null when the server gave no link this app trusts. */
        data class Console(val url: String?) : Answer
    }

    data class State(
        val access: SetupAccess = SetupAccess.OFF,
        /** The cards that wait for something, and the ones answered while the chat was open. */
        val cards: List<SetupAction> = emptyList(),
        val answers: Map<String, Answer> = emptyMap(),
        /** The card whose answer is on its way to the agent. */
        val handingOver: String? = null,
        val isManager: Boolean = false,
        /** The list could not be read; shown cards may be out of date. */
        val isStale: Boolean = false,
        /** Files picked for an upload card, by its id. */
        val files: Map<String, List<StagedFile>> = emptyMap(),
        /** Upload cards for which the last pick was not taken as it was. */
        val refusedPicks: Set<String> = emptySet(),
        /** A card was shown here that this sign-in may not read; signing in again adds it. */
        val needsSignIn: Boolean = false,
    )

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    private var listed: List<SetupAction> = emptyList()
    private val answeredHere = mutableSetOf<String>()

    /** An answer's turn that waits for the chat to be free. */
    private var waiting: SetupContinuation? = null
    private var polling: Job? = null
    private var isShown = false
    private val uploads = mutableMapOf<String, ChatAttachments>()
    private var streamedCard = false

    /** Counts list reads, so a late one never replaces what an answer told since. */
    private var generation = 0
    private var isShutDown = false

    private fun update(change: (State) -> State) {
        if (!isShutDown) mutableState.value = change(mutableState.value)
    }

    private fun publishCards() {
        val time = now()
        update { state ->
            state.copy(
                access = tools?.access?.invoke() ?: SetupAccess.OFF,
                needsSignIn = streamedCard && tools?.access?.invoke() == SetupAccess.SIGN_IN,
                isManager = tools?.isManager?.invoke() == true,
                cards = listed.filter { it.isOpen(time) || it.continuationOwed || it.id in answeredHere },
            )
        }
        pollWhileWaiting()
    }

    private fun hasOpenCard(): Boolean = state.value.cards.any { it.isOpen(now()) }

    /** Reads the list again while the chat is on screen and a card in it still waits. */
    private fun pollWhileWaiting() {
        if (isShutDown || !isShown || polling?.isActive == true || !hasOpenCard()) return
        polling = scope.launch {
            while (isShown && hasOpenCard()) {
                delay(OPEN_CARD_RECHECK)
                read()
            }
        }
    }

    fun refresh() {
        scope.launch { read() }
    }

    /** A reply showed a card. It is never answered from the stream; the list is read for it. */
    fun onStreamedCard() {
        streamedCard = true
        refresh()
    }

    /**
     * Stages files for an upload card and uploads them. A file the card does not take, or one too
     * many, is left out and said. The caller has the person's consent.
     */
    fun attach(id: String, ask: SetupAsk.Upload, picked: List<PickedFile>) {
        val tools = tools ?: return
        if (isShutDown || picked.isEmpty()) return
        val staged = uploads.getOrPut(id) {
            ChatAttachments(scope, { tools.upload(it) }) { publishFiles() }
        }
        val limit = minOf(ask.maxBytes, ChatFiles.MAX_UPLOAD_BYTES)
        val room = if (ask.multiple) SetupRespondRequest.MAX_FILES - staged.files.size else 1 - staged.files.size
        val taken = picked.filter { ask.accepts(it.name, it.mimeType) && (it.size ?: 0) <= limit }.take(room.coerceAtLeast(0))
        update { it.copy(refusedPicks = if (taken.size == picked.size) it.refusedPicks - id else it.refusedPicks + id) }
        staged.add(taken)
        staged.start()
    }

    fun removeFile(id: String, fileId: Int) {
        update { it.copy(refusedPicks = it.refusedPicks - id) }
        uploads[id]?.remove(fileId)
    }

    fun retryFile(id: String, fileId: Int) {
        uploads[id]?.retry(fileId)
    }

    private fun publishFiles() = update { state -> state.copy(files = uploads.mapValues { it.value.files }) }

    /** Reads the cards while the chat is on screen, and again while one of them waits. */
    fun onShown() {
        isShown = true
        refresh()
        pollWhileWaiting()
    }

    fun onHidden() {
        isShown = false
        polling?.cancel()
    }

    /** The cards as the server has them now; null when they could not be read. */
    private suspend fun read(): List<SetupAction>? {
        val tools = tools ?: return null
        val key = sessionKey() ?: return null
        if (isShutDown) return null
        if (tools.access() != SetupAccess.ON) {
            listed = emptyList()
            publishCards()
            return null
        }
        generation += 1
        val read = generation
        return try {
            // A card of another chat is never shown here, whatever the server sends.
            val cards = tools.relay.setupActions(workspaceId, key).actions.filter { it.sessionKey == key }
            if (read != generation || isShutDown) return null
            listed = cards.sortedBy { it.createdAt }
            update { it.copy(isStale = false) }
            publishCards()
            cards
        } catch (e: CancellationException) {
            throw e
        } catch (e: RelayError) {
            if (read != generation) return null
            // What this person may no longer read is not kept on screen.
            if (e is RelayError.SignedOut || (e is RelayError.Server && e.status in ENDED)) {
                listed = emptyList()
                publishCards()
            } else {
                update { it.copy(isStale = it.cards.isNotEmpty()) }
            }
            null
        }
    }

    private fun answer(id: String, answer: Answer?) {
        update { it.copy(answers = if (answer == null) it.answers - id else it.answers + (id to answer)) }
    }

    /** Sends one answer. A second press while it is on its way sends nothing. */
    fun respond(id: String, response: SetupResponse) {
        val tools = tools ?: return
        val key = sessionKey() ?: return
        if (isShutDown || state.value.answers[id] == Answer.Sending) return
        answeredHere += id
        answer(id, Answer.Sending)
        scope.launch {
            val result = try {
                tools.relay.respondSetupAction(workspaceId, id, response)
            } catch (e: CancellationException) {
                throw e
            } catch (e: RelayError) {
                failed(id, e)
                return@launch
            } catch (e: IllegalArgumentException) {
                answer(id, Answer.Failed(Problem.REFUSED, null))
                return@launch
            }
            if (result.action.id != id || result.action.sessionKey != key) {
                settleUnknown(id, null)
                return@launch
            }
            val next = result.continuation?.takeIf { it.sessionKey == key && it.actionId == id }
            // A list read that began before the answer must not bring the open card back.
            generation += 1
            replace(result.action.copy(continuationOwed = next != null))
            answer(id, null)
            uploads.remove(id)?.clear()
            if (next != null) send(next) else read()
        }
    }

    private fun replace(card: SetupAction) {
        listed = listed.map { if (it.id == card.id) card else it }
        publishCards()
    }

    private suspend fun failed(id: String, error: RelayError) {
        if (error is RelayError.SetupConflict) {
            error.action?.takeIf { it.id == id && it.sessionKey == sessionKey() }?.let {
                generation += 1
                replace(it)
            }
            if (error.code == CONSOLE_REQUIRED) {
                answer(id, Answer.Console(trustedConsoleUrl(error.consoleUrl, tools?.consoleOrigin?.invoke())))
            } else {
                answer(id, Answer.Failed(Problem.CHANGED, error.requestId))
                read()
            }
            return
        }
        val problem = when (error) {
            is RelayError.SignedOut -> Problem.FORBIDDEN
            is RelayError.Network -> Problem.OFFLINE.takeIf { !error.mayHaveReachedServer }
            is RelayError.Malformed -> null
            is RelayError.Server -> when {
                error.code == "scope_required" -> Problem.SCOPE
                error.code == "client_unavailable" || error.code == "unsupported" -> Problem.OFF
                error.status == 403 || error.status == 401 -> Problem.FORBIDDEN
                error.status == 404 -> Problem.GONE
                error.status == 429 -> Problem.LIMITED
                error.status in 400..499 && error.status != 408 -> Problem.REFUSED
                else -> null
            }
        }
        if (problem == null) {
            settleUnknown(id, error.requestId)
            return
        }
        answer(id, Answer.Failed(problem, error.requestId))
        if (problem == Problem.GONE || problem == Problem.OFF) read()
    }

    /** The answer may have been taken: only the card, read again, says what may be done now. */
    private suspend fun settleUnknown(id: String, requestId: String?) {
        val card = read()?.firstOrNull { it.id == id }
        answer(
            id,
            when {
                card == null -> Answer.Failed(Problem.UNVERIFIED, requestId)
                card.isOpen(now()) -> Answer.Failed(Problem.UNKNOWN, requestId)
                else -> null
            },
        )
    }

    /** The chat's own console page, for a card that is only finished there. */
    fun consoleChatUrl(): String? {
        val origin = tools?.consoleOrigin?.invoke() ?: return null
        val key = sessionKey() ?: return null
        val query = java.net.URLEncoder.encode(key, "UTF-8")
        return "$origin/workspaces/${java.net.URLEncoder.encode(workspaceId, "UTF-8")}/chat?session=$query"
    }

    /** Sends the answer of [id] on to the agent again; offered only while the list says it is owed. */
    fun handOverAgain(id: String) {
        val key = sessionKey() ?: return
        val card = listed.firstOrNull { it.id == id && it.continuationOwed } ?: return
        val agent = agentOf(key) ?: return
        send(SetupContinuation(key, agent, card.id))
    }

    private fun send(next: SetupContinuation) {
        if (handOver(next)) {
            waiting = null
            update { it.copy(handingOver = next.actionId) }
        } else {
            waiting = next
        }
    }

    /** The chat is free again: what waited is sent only if the list still says it is owed. */
    fun onIdle() {
        val next = waiting
        scope.launch {
            val cards = read() ?: return@launch
            if (next == null || waiting != next) return@launch
            if (cards.any { it.id == next.actionId && it.continuationOwed }) send(next) else waiting = null
        }
    }

    /** The hand-over turn ended, however it did; [after] delays the read while another request sends it. */
    fun handOverEnded(after: kotlin.time.Duration = kotlin.time.Duration.ZERO) {
        if (state.value.handingOver == null) return
        scope.launch {
            delay(after)
            // Read first, so that the button never shows for an answer the agent has just had.
            read()
            update { it.copy(handingOver = null) }
        }
    }

    fun shutdown() {
        isShutDown = true
        polling?.cancel()
        uploads.values.forEach { it.clear() }
    }

    companion object {
        val OPEN_CARD_RECHECK = 15.seconds
        private const val MAXIMUM_URL = 2048
        private const val CONSOLE_REQUIRED = "console_required"
        private val ENDED = setOf(401, 403, 404)

        /** A link is followed only to the console this server names. */
        fun trustedConsoleUrl(url: String?, origin: String?): String? {
            if (origin == null) return null
            return url?.takeIf { it.length <= MAXIMUM_URL && it.none { c -> c <= ' ' || c == '\\' } && it.startsWith("$origin/") }
        }

        /** A session key names its agent: `agent:<key>:…`. */
        fun agentOf(sessionKey: String): String? =
            sessionKey.split(':').takeIf { it.size > 2 && it[0] == "agent" }?.get(1)?.takeIf { it.isNotEmpty() }
    }
}
