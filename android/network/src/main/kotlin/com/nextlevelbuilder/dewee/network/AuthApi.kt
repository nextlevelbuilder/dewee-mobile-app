package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.TokenResponse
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

    override suspend fun refresh(refreshToken: String, clientId: String): TokenResponse =
        tokenCall("refresh", encode(RefreshBody.serializer(), RefreshBody(refreshToken = refreshToken, clientId = clientId)))

    override suspend fun revoke(token: String, clientId: String) {
        val body = encode(RevokeBody.serializer(), RevokeBody(token = token, clientId = clientId, tokenTypeHint = "refresh_token"))
        transport.call(transport.request(transport.url("auth", "revoke")).post(body).build(), JsonObject.serializer())
    }

    private suspend fun tokenCall(route: String, body: RequestBody): TokenResponse {
        val request = transport.request(transport.url("auth", route)).post(body).build()
        val response = transport.call(request, TokenResponse.serializer())
        if (!response.isUsable) throw RelayError.Malformed(request.header(RequestTracingInterceptor.REQUEST_ID), null)
        return response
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
