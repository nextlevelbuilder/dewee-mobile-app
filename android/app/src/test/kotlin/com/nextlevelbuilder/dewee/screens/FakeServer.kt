package com.nextlevelbuilder.dewee.screens

import com.nextlevelbuilder.dewee.network.RelayTransport
import com.nextlevelbuilder.dewee.network.RequestTracingInterceptor
import java.io.IOException
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.asResponseBody
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import okio.Source
import okio.Timeout
import okio.buffer

/** One request the app sent. [path] leaves the workspace out: `approvals`, `chat/stream`, `me`. */
class Sent(val request: Request, val workspaceId: String?, val path: String, val body: String?) {
    val method: String get() = request.method
    val idempotencyKey: String? get() = request.header("Idempotency-Key")

    fun query(name: String): String? = request.url.queryParameter(name)

    fun json(): JsonObject = Json.parseToJsonElement(checkNotNull(body)).jsonObject

    fun text(field: String): String? = json()[field]?.jsonPrimitive?.content
}

sealed interface Answer {
    data class Body(val status: Int, val json: JsonElement) : Answer

    /** An event stream; without an [end] it stays open until the app closes it, and sends what is put in [later]. */
    class Events(val text: String, val end: End) : Answer {
        val later = LinkedBlockingQueue<String>()

        enum class End { CLOSED, OPEN, BROKEN }
    }

    /** Provably never reached the server. */
    data object NotSent : Answer

    /** The connection broke after the request was out, so its outcome is unknown. */
    data object Lost : Answer

    companion object {
        fun ok(json: JsonElement): Answer = Body(200, json)

        fun error(status: Int, code: String, vararg more: Pair<String, Any?>): Answer =
            Body(status, obj("error" to obj("code" to code, "message" to "Refused by the test server.", *more)))
    }
}

/**
 * The relay, inside the test: the app's own HTTP client talks to it, and it answers by path from
 * [SampleWorkspace] unless the test set another answer. Nothing leaves the process.
 */
class FakeServer : Interceptor {
    val sent = CopyOnWriteArrayList<Sent>()
    private val answers = ConcurrentHashMap<String, (Sent) -> Answer>()
    private val closed = CountDownLatch(1)

    @Volatile
    var isOffline = false

    /** Answers "METHOD path" from now on. The newest answer for a path wins. */
    fun on(route: String, answer: (Sent) -> Answer) {
        answers[route] = answer
    }

    fun sent(route: String): List<Sent> = sent.filter { "${it.method} ${it.path}" == route }

    fun close() = closed.countDown()

    fun transport(): RelayTransport = RelayTransport(
        baseUrl = "https://$HOST$BASE_PATH".toHttpUrl(),
        http = OkHttpClient.Builder().addInterceptor(RequestTracingInterceptor()).addInterceptor(this).build(),
    )

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val parts = request.url.pathSegments.drop(3)
        val inWorkspace = parts.size > 2 && parts[0] == "workspaces"
        val path = (if (inWorkspace) parts.drop(2) else parts).joinToString("/")
        val body = request.body?.let { Buffer().also(it::writeTo).readUtf8() }
        val item = Sent(request, if (inWorkspace) parts[1] else null, path, body)
        sent += item
        if (isOffline) throw UnknownHostException(HOST)
        val answer = answers["${item.method} $path"]?.invoke(item) ?: Answer.error(404, "not_found")
        val response = Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("test")
        return when (answer) {
            Answer.NotSent -> throw UnknownHostException(HOST)
            Answer.Lost -> throw IOException("connection reset")
            is Answer.Body -> response.code(answer.status).body(answer.json.toString().toResponseBody(JSON)).build()
            is Answer.Events -> response.code(200).body(events(answer, chain.call()).buffer().asResponseBody(EVENTS)).build()
        }
    }

    private fun events(answer: Answer.Events, call: Call): Source = object : Source {
        private val text = Buffer().writeUtf8(answer.text)

        override fun read(sink: Buffer, byteCount: Long): Long {
            if (!text.exhausted()) return text.read(sink, byteCount)
            if (answer.end == Answer.Events.End.CLOSED) return -1
            while (answer.end == Answer.Events.End.OPEN && !call.isCanceled()) {
                answer.later.poll()?.let { return text.writeUtf8(it).read(sink, byteCount) }
                if (closed.await(20, TimeUnit.MILLISECONDS)) return -1
            }
            throw IOException("connection reset")
        }

        override fun timeout(): Timeout = Timeout.NONE

        override fun close() = Unit
    }

    companion object {
        const val HOST = "relay.example.invalid"
        private const val BASE_PATH = "/api/client/v1/"
        private val JSON = "application/json".toMediaType()
        private val EVENTS = "text/event-stream".toMediaType()
    }
}

fun obj(vararg fields: Pair<String, Any?>): JsonObject = JsonObject(fields.associate { (name, value) -> name to json(value) })

fun arr(items: Iterable<Any?>): JsonArray = JsonArray(items.map(::json))

fun arr(vararg items: Any?): JsonArray = arr(items.asList())

private fun json(value: Any?): JsonElement = when (value) {
    null -> JsonNull
    is JsonElement -> value
    is Boolean -> JsonPrimitive(value)
    is Number -> JsonPrimitive(value)
    is Iterable<*> -> arr(value)
    else -> JsonPrimitive(value.toString())
}

/** The same object with some fields replaced. */
fun JsonObject.with(vararg fields: Pair<String, Any?>): JsonObject = JsonObject(this + obj(*fields))

fun event(name: String, vararg data: Pair<String, Any?>): String = "event: $name\ndata: ${obj(*data)}\n\n"
