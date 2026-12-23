package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.TokenResponse
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/** The relay's token endpoints. These calls never carry a bearer token. */
interface AuthApi {
    suspend fun exchange(code: String, codeVerifier: String, redirectUri: String, clientId: String): TokenResponse

    suspend fun refresh(refreshToken: String, clientId: String): TokenResponse

    suspend fun revoke(token: String, clientId: String)
}

class RelayAuthApi(private val transport: RelayTransport) : AuthApi {
    override suspend fun exchange(code: String, codeVerifier: String, redirectUri: String, clientId: String): TokenResponse =
        tokenCall(
            "exchange",
            encode(ExchangeBody.serializer(), ExchangeBody(grantType = "authorization_code", code = code, codeVerifier = codeVerifier, redirectUri = redirectUri, clientId = clientId)),
        )

    /**
     * Runs to its end even when the caller is cancelled: once the request left, the relay may have
     * rotated the pair, and an answer nobody stores would end the sign-in.
     */
    override suspend fun refresh(refreshToken: String, clientId: String): TokenResponse = withContext(NonCancellable) {
        tokenCall("refresh", encode(RefreshBody.serializer(), RefreshBody(refreshToken = refreshToken, clientId = clientId)))
    }

    /** Also runs to its end: leaving the screen must not leave the old sign-in live. */
    override suspend fun revoke(token: String, clientId: String): Unit = withContext(NonCancellable) {
        val body = encode(RevokeBody.serializer(), RevokeBody(token = token, clientId = clientId, tokenTypeHint = "refresh_token"))
        transport.call(transport.request(transport.url("auth", "revoke")).post(body).build(), JsonObject.serializer())
    }

    private suspend fun tokenCall(route: String, body: RequestBody): TokenResponse {
        val request = transport.request(transport.url("auth", route)).post(body).build()
        // TokenResponse refuses anything but a Bearer pair with a positive lifetime (Malformed).
        return transport.call(request, TokenResponse.serializer())
    }

    private fun <B> encode(serializer: KSerializer<B>, body: B): RequestBody =
        RelayJson.json.encodeToString(serializer, body).toRequestBody(RelayTransport.JSON)
}

@Serializable
internal data class ExchangeBody(
    @SerialName("grant_type") val grantType: String,
    val code: String,
    @SerialName("code_verifier") val codeVerifier: String,
    @SerialName("redirect_uri") val redirectUri: String,
    @SerialName("client_id") val clientId: String,
)

@Serializable
internal data class RefreshBody(
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("client_id") val clientId: String,
)

@Serializable
internal data class RevokeBody(
    val token: String,
    @SerialName("client_id") val clientId: String,
    @SerialName("token_type_hint") val tokenTypeHint: String,
)
