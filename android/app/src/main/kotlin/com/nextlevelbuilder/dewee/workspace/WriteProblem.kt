package com.nextlevelbuilder.dewee.workspace

import com.nextlevelbuilder.dewee.network.RelayError

/** Why a change the person asked for did not end as asked. */
enum class WriteProblem {
    /** It may or may not have happened. */
    UNCONFIRMED,

    /** Nothing left the device. */
    NOT_SENT,
    RATE_LIMITED,

    /** It changed meanwhile, or the same change is still running. */
    CONFLICT,
    DENIED,
    SIGNED_OUT,
    NEEDS_SIGN_IN,
    GONE,
    UNAVAILABLE,

    /** The server offered a page this app will not open. */
    UNSAFE_LINK,
    REFUSED,
    ;

    /** Whether the same change is worth sending again under its own key. */
    val canRetry: Boolean get() = this == UNCONFIRMED || this == NOT_SENT || this == RATE_LIMITED || this == CONFLICT
}

fun writeProblemOf(error: RelayError): WriteProblem = when (error) {
    is RelayError.Network -> if (error.mayHaveReachedServer) WriteProblem.UNCONFIRMED else WriteProblem.NOT_SENT
    is RelayError.Malformed -> WriteProblem.UNCONFIRMED
    is RelayError.SignedOut -> WriteProblem.SIGNED_OUT
    is RelayError.Server -> when {
        error.code == "scope_required" -> WriteProblem.NEEDS_SIGN_IN
        error.code == "client_unavailable" -> WriteProblem.UNAVAILABLE
        error.status == 401 -> WriteProblem.SIGNED_OUT
        error.status == 403 -> WriteProblem.DENIED
        error.status == 404 -> WriteProblem.GONE
        error.status == 409 -> WriteProblem.CONFLICT
        error.status == 429 -> WriteProblem.RATE_LIMITED
        error.status >= 500 -> WriteProblem.UNCONFIRMED
        else -> WriteProblem.REFUSED
    }
}
