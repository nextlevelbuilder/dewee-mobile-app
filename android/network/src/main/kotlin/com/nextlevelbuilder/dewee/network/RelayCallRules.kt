package com.nextlevelbuilder.dewee.network

import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.Interceptor
import okhttp3.MediaType
import okhttp3.OkHttpClient
import okhttp3.RequestBody
import okhttp3.Response
import okhttp3.ResponseBody.Companion.asResponseBody
import okio.Buffer
import okio.BufferedSink
import okio.ForwardingSource
import okio.Source
import okio.buffer

/**
 * Rules every relay call follows, whatever client it is sent with:
 *
 * - No redirect is followed: a 307 would send a code, a token or a message to another address.
 * - A request with a body leaves the device at most once per call. The HTTP client otherwise
 *   repeats it by itself after a lost connection or a `Retry-After: 0`, which could act twice and
 *   would hide that the first one may have arrived.
 * - A stream may be quiet while an agent works, and one of its events has a bounded size.
 */
internal fun OkHttpClient.withRelayRules(): OkHttpClient = newBuilder()
    .followRedirects(false)
    .followSslRedirects(false)
    .apply { interceptors().add(0, Interceptor(::applyRules)) }
    .build()

private const val EVENT_STREAM = "text/event-stream"
private const val STREAM_SILENCE_SECONDS = 90
private const val MAX_EVENT_BYTES = 1024 * 1024

private fun applyRules(chain: Interceptor.Chain): Response {
    val request = chain.request()
    val body = request.body
    val sent = if (body == null) request else request.newBuilder().method(request.method, SingleSend(body)).build()
    if (request.header("Accept") != EVENT_STREAM) return chain.proceed(sent)
    val response = chain.withReadTimeout(STREAM_SILENCE_SECONDS, TimeUnit.SECONDS).proceed(sent)
    if (!response.isSuccessful) return response
    val events = BoundedEvents(response.body.source()).buffer()
    return response.newBuilder()
        .body(events.asResponseBody(response.body.contentType(), response.body.contentLength()))
        .build()
}

private class SingleSend(private val body: RequestBody) : RequestBody() {
    override fun contentType(): MediaType? = body.contentType()

    override fun contentLength(): Long = body.contentLength()

    override fun isOneShot(): Boolean = true

    override fun writeTo(sink: BufferedSink) = body.writeTo(sink)
}

/** Fails once the bytes since the last empty line, which ends an event, pass [MAX_EVENT_BYTES]. */
private class BoundedEvents(source: Source) : ForwardingSource(source) {
    private val chunk = Buffer()
    private var eventBytes = 0
    private var lineBytes = 0
    private var afterCarriageReturn = false

    override fun read(sink: Buffer, byteCount: Long): Long {
        val read = delegate.read(chunk, byteCount)
        if (read == -1L) return -1L
        val bytes = chunk.readByteArray()
        bytes.forEach(::count)
        sink.write(bytes)
        return read
    }

    private fun count(byte: Byte) {
        val lineFeed = byte == '\n'.code.toByte()
        val carriageReturn = byte == '\r'.code.toByte()
        when {
            lineFeed && afterCarriageReturn -> Unit
            lineFeed || carriageReturn -> {
                if (lineBytes == 0) eventBytes = 0
                lineBytes = 0
            }
            else -> {
                lineBytes++
                if (++eventBytes > MAX_EVENT_BYTES) throw IOException("stream event is too large")
            }
        }
        afterCarriageReturn = carriageReturn
    }
}
