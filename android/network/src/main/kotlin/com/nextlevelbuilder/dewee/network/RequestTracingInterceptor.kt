package com.nextlevelbuilder.dewee.network

import java.security.SecureRandom
import java.util.UUID
import okhttp3.Interceptor
import okhttp3.Response

/**
 * Puts an `X-Request-Id` (UUIDv4) and a W3C `traceparent` on every call. A request id the caller
 * already set is kept, so the id shown in an error is the one the server logged. The relay does
 * not read `traceparent` yet (dewee#4258); sending it now keeps the client ready for trace parity.
 */
class RequestTracingInterceptor(
    private val random: SecureRandom = SecureRandom(),
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val requestId = request.header(REQUEST_ID)?.takeIf(::isRequestId) ?: newRequestId()
        return chain.proceed(
            request.newBuilder()
                .header(REQUEST_ID, requestId)
                .header(TRACEPARENT, newTraceparent())
                .build(),
        )
    }

    /** `00-<32 hex trace id>-<16 hex span id>-01`; all-zero ids are invalid and redrawn. */
    fun newTraceparent(): String = "00-${randomHex(16)}-${randomHex(8)}-01"

    private fun randomHex(bytes: Int): String {
        val buffer = ByteArray(bytes)
        do {
            random.nextBytes(buffer)
        } while (buffer.all { it == 0.toByte() })
        return buffer.joinToString("") { "%02x".format(it) }
    }

    companion object {
        const val REQUEST_ID = "X-Request-Id"
        const val TRACEPARENT = "traceparent"

        private val UUID_PATTERN = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
        val TRACEPARENT_PATTERN = Regex("^00-[0-9a-f]{32}-[0-9a-f]{16}-01$")

        fun newRequestId(): String = UUID.randomUUID().toString()

        fun isRequestId(value: String): Boolean = UUID_PATTERN.matches(value)
    }
}
