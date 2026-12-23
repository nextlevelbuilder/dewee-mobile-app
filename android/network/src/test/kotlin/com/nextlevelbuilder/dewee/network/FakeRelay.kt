package com.nextlevelbuilder.dewee.network

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import okhttp3.Headers.Companion.toHeaders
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

/** In-process stand-in for the relay: answers by path, records what the client sent. */
class FakeRelay : Interceptor {
    class Recorded(val request: Request, val body: String?)

    sealed interface Answer {
        data class Body(val status: Int, val text: String, val contentType: String = "application/json") : Answer
        class Bytes(val bytes: ByteArray, val headers: Map<String, String>, val announcesLength: Boolean = true) : Answer
        data class Fail(val error: IOException) : Answer
    }

    val requests = CopyOnWriteArrayList<Recorded>()
    private val answers = mutableMapOf<String, ArrayDeque<Answer>>()

    fun on(path: String, vararg answer: Answer) = synchronized(answers) {
        answers.getOrPut(path) { ArrayDeque() }.addAll(answer)
    }

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val body = request.body?.let { Buffer().also(it::writeTo).readUtf8() }
        requests += Recorded(request, body)
        val path = request.url.encodedPath.removePrefix(BASE_PATH)
        val answer = synchronized(answers) { answers[path]?.removeFirstOrNull() }
            ?: Answer.Body(404, """{"error":{"code":"not_found","message":"no fake for $path"}}""")
        return when (answer) {
            is Answer.Fail -> throw answer.error
            is Answer.Body -> Response.Builder()
                .request(request)
                .protocol(Protocol.HTTP_1_1)
                .code(answer.status)
                .message("fake")
                .body(answer.text.toResponseBody(answer.contentType.toMediaType()))
                .build()
            is Answer.Bytes -> Response.Builder()
                .request(request)
                .protocol(Protocol.HTTP_1_1)
                .code(200)
                .message("fake")
                .headers(answer.headers.toHeaders())
                .body(Buffer().write(answer.bytes).asResponseBody(null, if (answer.announcesLength) answer.bytes.size.toLong() else -1))
                .build()
        }
    }

    fun transport(): RelayTransport = RelayTransport(
        baseUrl = BASE_URL.toHttpUrl(),
        http = OkHttpClient.Builder()
            .addInterceptor(RequestTracingInterceptor())
            .addInterceptor(this)
            .build(),
    )

    companion object {
        const val BASE_URL = "https://relay.example.invalid/api/client/v1/"
        private const val BASE_PATH = "/api/client/v1/"

        fun fixture(file: String): String = com.nextlevelbuilder.dewee.core.ConformanceSuite.read(file)
    }
}

/** A token source that hands out fixed tokens and counts refreshes. */
class StaticTokens(private var current: String?, private val fresh: String? = null) : AccessTokenSource {
    var refreshes = 0
        private set

    override suspend fun accessToken(): String? = current

    override suspend fun refreshAfterUnauthorized(rejected: String): String? {
        refreshes++
        current = fresh
        return fresh
    }
}
