package com.nextlevelbuilder.dewee.auth

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/** RFC 7636 PKCE with the S256 method only; `plain` is never offered. */
object Pkce {
    const val METHOD = "S256"

    private val VERIFIER_PATTERN = Regex("^[A-Za-z0-9._~-]{43,128}$")
    private val encoder = Base64.getUrlEncoder().withoutPadding()

    /** 32 random bytes, base64url without padding: 43 characters. */
    fun newVerifier(random: SecureRandom = SecureRandom()): String = randomToken(random)

    fun challenge(verifier: String): String {
        require(VERIFIER_PATTERN.matches(verifier)) { "Invalid PKCE code verifier." }
        val digest = MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII))
        return encoder.encodeToString(digest)
    }

    /** Unguessable value for `state` and the verifier. */
    fun randomToken(random: SecureRandom = SecureRandom()): String {
        val bytes = ByteArray(32)
        random.nextBytes(bytes)
        return encoder.encodeToString(bytes)
    }
}
