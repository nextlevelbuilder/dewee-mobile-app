package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.IdempotencyKey
import com.nextlevelbuilder.dewee.core.RelayJson
import java.io.OutputStream
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.SerializationStrategy
import kotlinx.serialization.json.JsonObject
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

/**
 * One call as the signed-in member. A 401 refreshes the sign-in once and repeats the same request
 * with the same request id and the same idempotency key, so it stays one operation for the server
 * and for support.
 */
internal class MemberCalls(
    private val transport: RelayTransport,
    private val tokens: AccessTokenSource,
) {
    fun url(vararg segments: String): HttpUrl = transport.url(*segments)

    fun workspaceUrl(workspaceId: String, vararg segments: String): HttpUrl {
        require(workspaceId.isNotBlank() && workspaceId.length <= 128) { "Invalid workspace id." }
        return transport.url("workspaces", workspaceId, *segments)
    }

    suspend fun <T> get(url: HttpUrl, deserializer: DeserializationStrategy<T>): T =
        authorized(transport.request(url).get()) { transport.call(it, deserializer) }

    /** For answers whose rows the contract leaves untyped. */
    suspend fun <T> getObject(url: HttpUrl, parse: (JsonObject) -> T): T =
        authorized(transport.request(url).get()) { request ->
            transport.call(request, conflict = null) { parse(RelayJson.json.decodeFromString(JsonObject.serializer(), it)) }
        }

    /** [key] goes on the routes whose contract asks for one, and on no other. */
    suspend fun <T> post(
        url: HttpUrl,
        body: RequestBody,
        deserializer: DeserializationStrategy<T>,
        key: IdempotencyKey? = null,
        conflict: ConflictReader? = null,
    ): T {
        val builder = transport.request(url).post(body)
        if (key != null) builder.header("Idempotency-Key", key.value)
        return authorized(builder) { request ->
            transport.call(request, conflict) { RelayJson.json.decodeFromString(deserializer, it) }
        }
    }

    suspend fun <T> patch(url: HttpUrl, body: RequestBody, deserializer: DeserializationStrategy<T>): T =
        authorized(transport.request(url).patch(body)) { transport.call(it, deserializer) }

    suspend fun <T> delete(url: HttpUrl, deserializer: DeserializationStrategy<T>): T =
        authorized(transport.request(url).delete()) { transport.call(it, deserializer) }

    suspend fun <T> put(url: HttpUrl, body: RequestBody, deserializer: DeserializationStrategy<T>): T =
        authorized(transport.request(url).put(body)) { transport.call(it, deserializer) }

    suspend fun <T> download(
        url: HttpUrl,
        body: RequestBody,
        into: OutputStream,
        maxBytes: Long,
        result: (Response, size: Long) -> T,
    ): T = authorized(transport.request(url).header("Accept", "*/*").post(body)) {
        transport.download(it, into, maxBytes, result)
    }

    private suspend fun <T> authorized(request: Request.Builder, send: suspend (Request) -> T): T {
        val token = tokens.accessToken() ?: throw RelayError.SignedOut()
        return try {
            send(request.header("Authorization", "Bearer $token").build())
        } catch (e: RelayError.Server) {
            if (e.status != 401) throw e
            val fresh = tokens.refreshAfterUnauthorized(token) ?: throw RelayError.SignedOut()
            send(request.header("Authorization", "Bearer $fresh").build())
        }
    }
}

/** Adds the query parameters that have a value. */
internal fun HttpUrl.with(vararg query: Pair<String, Any?>): HttpUrl = newBuilder().apply {
    query.forEach { (name, value) -> if (value != null) addQueryParameter(name, value.toString()) }
}.build()

internal fun <T> jsonBody(serializer: SerializationStrategy<T>, value: T): RequestBody =
    RelayJson.json.encodeToString(serializer, value).toRequestBody(RelayTransport.JSON)

/** The body of a write that carries nothing. */
internal fun emptyJsonBody(): RequestBody = "{}".toRequestBody(RelayTransport.JSON)

internal fun requireCursor(cursor: String?) {
    require(cursor == null || cursor.length in 1..512) { "cursor is malformed" }
}
