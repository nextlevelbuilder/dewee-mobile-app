package com.nextlevelbuilder.dewee.more

import com.nextlevelbuilder.dewee.core.AccountDeletionOverview
import com.nextlevelbuilder.dewee.core.AccountDeletionStatus
import com.nextlevelbuilder.dewee.core.AccountDeletionSubmit
import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.network.AccountRelay
import com.nextlevelbuilder.dewee.network.RelayError
import com.nextlevelbuilder.dewee.workspace.LoadState
import com.nextlevelbuilder.dewee.workspace.loadStateOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

/** How the person shows it is really them. The text is sent once and never kept or printed. */
sealed class DeletionProof(internal val text: String) {
    class EmailedCode(code: String) : DeletionProof(code.trim())

    class Password(password: String) : DeletionProof(password)

    val isFilled: Boolean get() = text.isNotEmpty()
}

/** What came of the last thing the person did on the deletion screen. */
sealed interface DeletionNotice {
    val requestId: String? get() = null

    /** [expiresAt] is the server's own time for the code. */
    data class CodeSent(val expiresAt: String) : DeletionNotice

    data object Cancelled : DeletionNotice

    /** Nothing happened: the code or password was not accepted. */
    data class ProofRefused(override val requestId: String?) : DeletionNotice

    /** Nothing happened: the server asks to wait. */
    data class TooMany(override val requestId: String?) : DeletionNotice

    data class NotSent(override val requestId: String?) : DeletionNotice

    /** The server refused, because something changed since it was read. */
    data class Changed(override val requestId: String?) : DeletionNotice

    data class CodeNotSent(override val requestId: String?) : DeletionNotice

    /** It may or may not have happened. The live state is read again and says which. */
    data class Unconfirmed(override val requestId: String?) : DeletionNotice
}

/**
 * Deleting the signed-in account: what it would do, the proof, the waiting period and the way back.
 *
 * It belongs to the account, not to a workspace, so it works when no workspace opens. The contract
 * has no idempotency key here, so a request whose outcome is unknown is never sent again: the live
 * state is read, and until it was read nothing can be submitted. Called on [parent]'s dispatcher.
 */
class AccountDeletionStore(
    private val relay: AccountRelay,
    private val parent: CoroutineScope,
    /** The server ended every sign-in with the request; the one on this device goes too. */
    private val onSignedOutEverywhere: () -> Unit,
) {
    enum class Working { SENDING_CODE, SUBMITTING, CANCELLING }

    data class State(
        val overview: LoadState<AccountDeletionOverview> = LoadState.Loading,
        val isReading: Boolean = false,
        val working: Working? = null,
        val notice: DeletionNotice? = null,
    ) {
        private val current: AccountDeletionOverview? get() = (overview as? LoadState.Content)?.takeIf { it.problem == null }?.value

        private val isSettled: Boolean get() = working == null && !isReading

        val canAct: Boolean get() = isSettled && current != null

        /** Every workspace that closes with the account must be agreed to by name first. */
        fun canSubmit(agreed: Set<String>, proof: DeletionProof?): Boolean =
            canAct && current?.canSubmit == true && agreed.containsAll(current?.confirmWorkspaceIds.orEmpty()) && proof?.isFilled == true

        val canCancel: Boolean get() = canAct && current?.pending?.status == AccountDeletionStatus.PENDING
    }

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    private var account = accountScope()
    private var reading: Job? = null

    private fun accountScope() = CoroutineScope(parent.coroutineContext + SupervisorJob(parent.coroutineContext.job))

    private fun update(change: (State) -> State) {
        mutableState.value = change(mutableState.value)
    }

    /** Reads the live state. Called whenever the screen is opened, because it may have changed elsewhere. */
    fun refresh() {
        reading?.cancel()
        update { it.copy(isReading = true) }
        reading = account.launch {
            val read = loadStateOf { relay.accountDeletion() }
            ensureActive()
            update { it.copy(overview = read, isReading = false) }
        }
    }

    fun dismissNotice() = update { it.copy(notice = null) }

    fun sendCode() {
        if (!state.value.canAct) return
        work(Working.SENDING_CODE, onFailure = ::codeFailure) {
            val answer = relay.sendAccountDeletionCode()
            if (answer.sent) DeletionNotice.CodeSent(answer.expiresAt) else DeletionNotice.CodeNotSent(null)
        }
    }

    /** Schedules the deletion with exactly the workspaces the person was shown and agreed to close. */
    fun submit(agreed: Set<String>, proof: DeletionProof) {
        if (!state.value.canSubmit(agreed, proof)) return
        val closing = (state.value.overview as LoadState.Content).value.confirmWorkspaceIds
        val body = when (proof) {
            is DeletionProof.EmailedCode -> AccountDeletionSubmit(code = proof.text, confirmWorkspaceIds = closing)
            is DeletionProof.Password -> AccountDeletionSubmit(password = proof.text, confirmWorkspaceIds = closing)
        }
        work(Working.SUBMITTING, onFailure = ::writeFailure) {
            val answer = relay.submitAccountDeletion(body)
            // What was scheduled, and until when, is shown from the state read next.
            val notice = if (answer.request.status == AccountDeletionStatus.PENDING) null else DeletionNotice.Unconfirmed(null)
            if (answer.signedOutEverywhere) {
                onSignedOutEverywhere()
                // The sign-in is ending and this store with it, so nothing more is read under it.
                awaitCancellation()
            }
            notice
        }
    }

    fun cancelDeletion() {
        if (!state.value.canCancel) return
        work(Working.CANCELLING, onFailure = ::writeFailure) {
            val answer = relay.cancelAccountDeletion()
            // No request in the answer means that none was waiting any more.
            val isCancelled = answer.request == null || answer.request?.status == AccountDeletionStatus.CANCELLED
            if (isCancelled) DeletionNotice.Cancelled else DeletionNotice.Unconfirmed(null)
        }
    }

    private fun work(kind: Working, onFailure: (RelayError) -> DeletionNotice, block: suspend () -> DeletionNotice?) {
        update { it.copy(working = kind, notice = null) }
        account.launch {
            val notice = try {
                block()
            } catch (e: RelayError) {
                onFailure(e)
            }
            ensureActive()
            update { it.copy(working = null, notice = notice) }
            if (kind != Working.SENDING_CODE) refresh()
        }
    }

    /** Sending a code changes nothing about the account, so a failure only asks to try again. */
    private fun codeFailure(e: RelayError): DeletionNotice = when {
        e is RelayError.Server && e.kind == RelayErrorKind.RATE_LIMITED -> DeletionNotice.TooMany(e.requestId)
        else -> DeletionNotice.CodeNotSent(e.requestId)
    }

    private fun writeFailure(e: RelayError): DeletionNotice = when (e) {
        is RelayError.Network -> if (e.mayHaveReachedServer) DeletionNotice.Unconfirmed(e.requestId) else DeletionNotice.NotSent(e.requestId)
        is RelayError.Server -> when (e.kind) {
            RelayErrorKind.DENIED, RelayErrorKind.INVALID -> DeletionNotice.ProofRefused(e.requestId)
            RelayErrorKind.RATE_LIMITED -> DeletionNotice.TooMany(e.requestId)
            RelayErrorKind.CONFLICT, RelayErrorKind.NOT_FOUND -> DeletionNotice.Changed(e.requestId)
            else -> DeletionNotice.Unconfirmed(e.requestId)
        }
        is RelayError.Malformed, is RelayError.SignedOut -> DeletionNotice.Unconfirmed(e.requestId)
    }

    /** The account ended or is being replaced; when this returns nothing of it is held here. */
    fun reset() {
        account.cancel()
        account = accountScope()
        reading = null
        mutableState.value = State()
    }
}
