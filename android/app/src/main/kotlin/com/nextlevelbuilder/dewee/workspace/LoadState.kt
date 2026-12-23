package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.core.RelayErrorKind
import com.nextlevelbuilder.dewee.network.RelayError

/** A failed read, with the request id the person can copy into a support request. */
sealed interface Problem {
    val requestId: String?

    /** The access behind what is shown has ended, so it must not stay on screen. */
    val endsAccess: Boolean
        get() = false
}

/** What a screen shows. Every failure keeps the request id the person can copy. */
sealed interface LoadState<out T> {
    data object Loading : LoadState<Nothing>

    data object Empty : LoadState<Nothing>

    /** [problem] is set when a later read failed: [value] stays visible and is marked as possibly out of date. */
    data class Content<T>(val value: T, val problem: Problem? = null) : LoadState<T>

    data class Offline(override val requestId: String?) : LoadState<Nothing>, Problem

    data class Failed(val kind: RelayErrorKind, override val requestId: String?) : LoadState<Nothing>, Problem {
        override val endsAccess: Boolean
            get() = when (kind) {
                RelayErrorKind.SIGNED_OUT, RelayErrorKind.DENIED, RelayErrorKind.NOT_A_MEMBER, RelayErrorKind.NOT_FOUND -> true
                else -> false
            }
    }

    /** The session flow switches to the sign-in screen; nothing to draw in between. */
    data object SignedOut : LoadState<Nothing>
}

/** The failed state of [error]; its `Offline` and `Failed` cases are also a [Problem]. */
fun failedState(error: RelayError): LoadState<Nothing> = when (error) {
    is RelayError.Network -> LoadState.Offline(error.requestId)
    is RelayError.SignedOut -> LoadState.SignedOut
    is RelayError.Server -> LoadState.Failed(error.kind, error.requestId)
    is RelayError.Malformed -> LoadState.Failed(RelayErrorKind.UNKNOWN, error.requestId)
}

fun problemOf(error: RelayError): Problem =
    failedState(error) as? Problem ?: LoadState.Failed(RelayErrorKind.SIGNED_OUT, error.requestId)

/** One read as a [LoadState]. Only relay failures become a state; anything else is a bug and is thrown. */
suspend fun <T> loadStateOf(isEmpty: (T) -> Boolean = { false }, read: suspend () -> T): LoadState<T> = try {
    val value = read()
    if (isEmpty(value)) LoadState.Empty else LoadState.Content(value)
} catch (e: RelayError) {
    failedState(e)
}
