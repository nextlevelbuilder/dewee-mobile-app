package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.ErrorEnvelope
import com.nextlevelbuilder.dewee.core.RelayJson
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerializationException
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/**
 * Shared plumbing for every relay call: base URL, request id, JSON decoding and the typed error
 * mapping. It never logs headers or bodies.
 */
class RelayTransport(
    val baseUrl: HttpUrl,
    val http: OkHttpClient,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    init {
        require(baseUrl.isHttps) { "The relay base URL must use https." }
        require(baseUrl.encodedPath.endsWith("/")) { "The relay base URL must end with '/'." }
    }

    fun url(vararg segments: String): HttpUrl = baseUrl.newBuilder().apply { segments.forEach(::addPathSegment) }.build()

    fun request(url: HttpUrl): Request.Builder = Request.Builder()
        .url(url)
        .header(RequestTracingInterceptor.REQUEST_ID, RequestTracingInterceptor.newRequestId())
        .header("Accept", "application/json")

    suspend fun <T> call(request: Request, deserializer: DeserializationStrategy<T>): T = withContext(io) {
        val requestId = request.header(RequestTracingInterceptor.REQUEST_ID)
        val response = try {
            http.newCall(request).execute()
        } catch (e: IOException) {
            throw RelayError.Network(requestId, e, RelayError.Network.mayHaveReachedServer(e))
        }
        response.use {
            if (!it.isSuccessful) throw errorOf(it)
            val text = try {
                it.body.string()
            } catch (e: IOException) {
                throw RelayError.Network(requestId, e)
            }
            try {
                RelayJson.json.decodeFromString(deserializer, text)
            } catch (e: SerializationException) {
                throw RelayError.Malformed(requestId, e)
            } catch (e: IllegalArgumentException) {
                throw RelayError.Malformed(requestId, e)
            }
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
        fun errorOf(response: Response): RelayError.Server {
            val requestId = response.request.header(RequestTracingInterceptor.REQUEST_ID)
            val envelope = try {
                RelayJson.json.decodeFromString(ErrorEnvelope.serializer(), response.peekBody(MAX_ERROR_BYTES).string())
            } catch (e: SerializationException) {
                null
            } catch (e: IllegalArgumentException) {
                null
            } catch (e: IOException) {
                null
            }
            return RelayError.Server(
                status = response.code,
                code = envelope?.error?.code ?: "http_${response.code}",
                serverMessage = envelope?.error?.message.orEmpty(),
                retryAfterSeconds = envelope?.error?.retryAfterSeconds,
                requestId = requestId,
            )
        }

        private const val MAX_ERROR_BYTES = 64L * 1024
    }
}
