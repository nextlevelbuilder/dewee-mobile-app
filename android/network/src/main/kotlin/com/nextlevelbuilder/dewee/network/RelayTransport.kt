package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ErrorEnvelope
import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.reason
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okio.Buffer

/**
 * Shared plumbing for every relay call: base URL, request id, JSON decoding and the typed error
 * mapping. It never logs headers or bodies.
 */
class RelayTransport(
    val baseUrl: HttpUrl,
    http: OkHttpClient,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    /** The given client with the rules every relay call follows; see [withRelayRules]. */
    val http: OkHttpClient = http.withRelayRules()

    init {
        require(baseUrl.isHttps) { "The relay base URL must use https." }
        require(baseUrl.encodedPath.endsWith("/")) { "The relay base URL must end with '/'." }
    }

    /** Each segment is encoded as one; an empty one, `.` and `..` would name another route and are refused. */
    fun url(vararg segments: String): HttpUrl {
        require(segments.none { it.isEmpty() || it == "." || it == ".." }) { "path segment is malformed" }
        return baseUrl.newBuilder().apply { segments.forEach(::addPathSegment) }.build()
    }

    fun request(url: HttpUrl): Request.Builder = Request.Builder()
        .url(url)
        .header(RequestTracingInterceptor.REQUEST_ID, RequestTracingInterceptor.newRequestId())
        .header("Accept", "application/json")

    suspend fun <T> call(request: Request, deserializer: DeserializationStrategy<T>): T =
        call(request, conflict = null) { RelayJson.json.decodeFromString(deserializer, it) }

    /**
     * Sends [request] and reads a JSON answer of a bounded size. Cancelling the caller closes the
     * connection; a write that was already on its way may still have been applied.
     */
    internal suspend fun <T> call(request: Request, conflict: ConflictReader?, decode: (String) -> T): T {
        val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
        return execute(request, conflict) { response ->
            val body = Buffer()
            copy(response, requestId, MAX_JSON_BYTES) { chunk -> body.write(chunk, chunk.size) }
            try {
                decode(body.readUtf8())
            } catch (e: IllegalArgumentException) {
                // A SerializationException is one too.
                throw RelayError.Malformed(requestId, e)
            }
        }
    }

    /**
     * Sends [request] and writes the answer's bytes to [into], at most [maxBytes] of them, then maps
     * the answer. A failure part way leaves the bytes written so far, so the caller drops them. An
     * exception from [into] itself is thrown as it is: it says nothing about the network.
     */
    internal suspend fun <T> download(
        request: Request,
        into: OutputStream,
        maxBytes: Long,
        result: (Response, size: Long) -> T,
    ): T {
        val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
        return execute(request, conflict = null) { response ->
            result(response, copy(response, requestId, maxBytes) { chunk -> chunk.writeTo(into) })
        }
    }

    private suspend fun <T> execute(
        request: Request,
        conflict: ConflictReader?,
        read: CoroutineScope.(Response) -> T,
    ): T = withContext(io) {
        val call = http.newCall(request)
        val finished = AtomicBoolean(false)
        // The calls below block, so the cancellation has to come from outside them.
        val watcher = launch(Dispatchers.Unconfined, CoroutineStart.UNDISPATCHED) {
            try {
                awaitCancellation()
            } finally {
                if (!finished.get()) call.cancel()
            }
        }
        try {
            val response = try {
                call.execute()
            } catch (e: IOException) {
                ensureActive()
                val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
                throw RelayError.Network(requestId, e, RelayError.Network.mayHaveReachedServer(e))
            }
            response.use {
                if (!it.isSuccessful) throw errorOf(it, conflict)
                read(it)
            }
        } finally {
            finished.set(true)
            watcher.cancel()
        }
    }

    /** Hands the body to [write] in chunks; stops once the caller is cancelled or it passes [maxBytes]. */
    private inline fun CoroutineScope.copy(
        response: Response,
        requestId: String?,
        maxBytes: Long,
        write: (Buffer) -> Unit,
    ): Long {
        if (response.body.contentLength() > maxBytes) throw RelayError.Malformed(requestId, null, tooLarge = true)
        val source = response.body.source()
        val chunk = Buffer()
        var total = 0L
        while (true) {
            ensureActive()
            val read = try {
                source.read(chunk, CHUNK_BYTES)
            } catch (e: IOException) {
                ensureActive()
                throw RelayError.Network(requestId, e)
            }
            if (read == -1L) return total
            total += read
            if (total > maxBytes) throw RelayError.Malformed(requestId, null, tooLarge = true)
            write(chunk)
        }
    }

    companion object {
        val JSON = "application/json; charset=utf-8".toMediaType()

        /** The production client: tracing headers, sane timeouts, no logging interceptor. */
        fun defaultHttpClient(): OkHttpClient = OkHttpClient.Builder()
            .addInterceptor(RequestTracingInterceptor())
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .build()

        /** Maps a non-2xx answer to [RelayError.Server], reading at most the error envelope. */
        fun errorOf(response: Response): RelayError.Server = errorOf(response, conflict = null)

        /** A 409 that [conflict] can read becomes its typed error; one it cannot read stays a plain error. */
        internal fun errorOf(response: Response, conflict: ConflictReader?): RelayError.Server {
            val requestId = response.request.header(RequestTracingInterceptor.REQUEST_ID)
            val text = try {
                response.peekBody(MAX_ERROR_BYTES).string()
            } catch (_: IOException) {
                ""
            }
            if (response.code == 409 && conflict != null) {
                readOrNull { conflict.read(text, requestId) }?.let { return it }
            }
            val error = readOrNull { RelayJson.json.decodeFromString(ErrorEnvelope.serializer(), text).error }
            return RelayError.Server(
                status = response.code,
                code = error?.code ?: "http_${response.code}",
                serverMessage = error?.message.orEmpty(),
                retryAfterSeconds = error?.retryAfterSeconds,
                requestId = requestId,
                reason = error?.reason,
            )
        }

        private inline fun <T> readOrNull(read: () -> T?): T? = try {
            read()
        } catch (_: IllegalArgumentException) {
            null
        }

        private const val CHUNK_BYTES = 64L * 1024
        private const val MAX_JSON_BYTES = 16L * 1024 * 1024
        private const val MAX_ERROR_BYTES = 256L * 1024
    }
}

/** Reads the 409 body of one route into its typed error, or null when it is another conflict. */
internal fun interface ConflictReader {
    fun read(body: String, requestId: String?): RelayError.Server?
}
