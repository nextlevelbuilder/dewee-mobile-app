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

    /**
     * No readable answer: offline, DNS, TLS, timeout or a connection lost mid-answer.
     * [mayHaveReachedServer] is false only when the request provably never left the device
     * (no route, DNS or connect failure, TLS handshake); otherwise the server may have acted on it.
     */
    class Network(
        override val requestId: String?,
        cause: Throwable,
        val mayHaveReachedServer: Boolean = true,
    ) : RelayError("network failure", cause) {
        companion object {
            /** Whether an I/O failure from executing a call could have happened after the request was sent. */
            fun mayHaveReachedServer(e: java.io.IOException): Boolean = when (e) {
                is java.net.UnknownHostException,
                is java.net.ConnectException,
                is java.net.NoRouteToHostException,
                is javax.net.ssl.SSLHandshakeException,
                -> false
                else -> true
            }
        }
    }

    /** An answer this build cannot read. */
    class Malformed(override val requestId: String?, cause: Throwable?) : RelayError("unreadable response", cause)

    /** No usable sign-in on this device. */
    class SignedOut : RelayError("signed out") {
        override val requestId: String? = null
    }
}
