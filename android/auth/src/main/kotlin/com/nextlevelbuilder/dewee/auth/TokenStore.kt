package com.nextlevelbuilder.dewee.auth

import com.nextlevelbuilder.dewee.core.RelayJson
import com.nextlevelbuilder.dewee.core.TokenResponse
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

@Serializable
data class StoredTokens(
    @SerialName("access_token") val accessToken: String,
    @SerialName("refresh_token") val refreshToken: String,
    @SerialName("access_expires_at_ms") val accessExpiresAtMs: Long,
    val scope: String,
) {
    fun expiresWithin(nowMs: Long, windowMs: Long): Boolean = nowMs + windowMs >= accessExpiresAtMs

    override fun toString(): String = "StoredTokens(accessExpiresAtMs=$accessExpiresAtMs, scope=$scope)"

    companion object {
        fun from(response: TokenResponse, nowMs: Long): StoredTokens = StoredTokens(
            accessToken = response.accessToken,
            refreshToken = response.refreshToken,
            accessExpiresAtMs = nowMs + response.expiresInSeconds * 1000,
            scope = response.scope,
        )
    }
}

/** Where the current sign-in lives. Implementations must be safe to call from any thread. */
interface TokenStore {
    fun load(): StoredTokens?

    fun save(tokens: StoredTokens)

    fun clear()
}

/** One opaque string slot (SharedPreferences on device). */
interface BlobStorage {
    fun read(): String?

    fun write(value: String)

    fun delete()
}

/**
 * AES-256-GCM with a fresh 12-byte nonce per write; output is base64(nonce || ciphertext+tag).
 * The key comes from the Android Keystore on device and never leaves it.
 */
class TokenCipher(private val key: () -> SecretKey, private val random: SecureRandom = SecureRandom()) {
    fun encrypt(plain: String): String {
        val nonce = ByteArray(NONCE_BYTES).also(random::nextBytes)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, nonce))
        val sealed = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.getEncoder().encodeToString(nonce + sealed)
    }

    /** Throws [GeneralSecurityException] when the blob was altered or the key changed. */
    fun decrypt(blob: String): String {
        val bytes = try {
            Base64.getDecoder().decode(blob)
        } catch (e: IllegalArgumentException) {
            throw GeneralSecurityException("Token blob is not base64.", e)
        }
        if (bytes.size <= NONCE_BYTES) throw GeneralSecurityException("Token blob is too short.")
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, bytes, 0, NONCE_BYTES))
        return String(cipher.doFinal(bytes, NONCE_BYTES, bytes.size - NONCE_BYTES), Charsets.UTF_8)
    }

    private companion object {
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val NONCE_BYTES = 12
        const val TAG_BITS = 128
    }
}

/**
 * Encrypted token store. A blob that cannot be decrypted or read (key reset after a restore,
 * tampering) is dropped and reads as signed out rather than crashing or guessing.
 */
class EncryptedTokenStore(
    private val storage: BlobStorage,
    private val cipher: TokenCipher,
) : TokenStore {
    @Synchronized
    override fun load(): StoredTokens? {
        val blob = storage.read() ?: return null
        return try {
            RelayJson.json.decodeFromString(StoredTokens.serializer(), cipher.decrypt(blob))
        } catch (e: GeneralSecurityException) {
            storage.delete()
            null
        } catch (e: SerializationException) {
            storage.delete()
            null
        } catch (e: IllegalArgumentException) {
            storage.delete()
            null
        }
    }

    @Synchronized
    override fun save(tokens: StoredTokens) {
        storage.write(cipher.encrypt(RelayJson.json.encodeToString(StoredTokens.serializer(), tokens)))
    }

    @Synchronized
    override fun clear() {
        storage.delete()
    }
}
