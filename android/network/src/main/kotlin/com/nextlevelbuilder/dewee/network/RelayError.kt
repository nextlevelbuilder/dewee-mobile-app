package com.nextlevelbuilder.dewee.network

/**
 * Every relay failure the UI can explain. Each carries the request id the person can copy into a
 * support request; none carries a credential or a response body beyond the server's own message.
 */
sealed class RelayError(message: String, cause: Throwable? = null) : Exception(message, cause) {
    abstract val requestId: String?

    /** The server answered with the error envelope (or a status without one). */
    class Server(
        val status: Int,
        val code: String,
        val serverMessage: String,
        val retryAfterSeconds: Long?,
        override val requestId: String?,
    ) : RelayError("HTTP $status $code") {
        /** The sign-in is gone for good: refreshing again cannot help. */
        val endsSignIn: Boolean
            get() = status == 401 || (status == 400 && code == "invalid_grant")
    }

    /** No answer: offline, DNS, TLS or timeout. Never a reason to sign out. */
    class Network(override val requestId: String?, cause: Throwable) : RelayError("network failure", cause)

    /** An answer this build cannot read. */
    class Malformed(override val requestId: String?, cause: Throwable?) : RelayError("unreadable response", cause)

    /** No usable sign-in on this device. */
    class SignedOut : RelayError("signed out") {
        override val requestId: String? = null
    }
}
