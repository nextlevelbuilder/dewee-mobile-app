package com.nextlevelbuilder.dewee.auth

import java.util.Base64
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class TokenStoreTest {
    private val key: SecretKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
    private val tokens = StoredTokens("dfa_SYNTHETIC_a", "dfr_SYNTHETIC_r", 1_000L, "workspaces chat")

    @Test
    fun roundTripsAndNeverStoresPlaintext() {
        val blob = MemoryBlob()
        val store = EncryptedTokenStore(blob, TokenCipher({ key }))
        store.save(tokens)
        assertEquals(tokens, store.load())
        assertFalse(blob.value.orEmpty().contains("SYNTHETIC"))
        assertFalse(tokens.toString().contains("SYNTHETIC"))
    }

    @Test
    fun tamperedBlobReadsAsSignedOutAndIsDropped() {
        val blob = MemoryBlob()
        val store = EncryptedTokenStore(blob, TokenCipher({ key }))
        store.save(tokens)
        val bytes = Base64.getDecoder().decode(blob.value)
        bytes[bytes.size - 1] = (bytes[bytes.size - 1].toInt() xor 1).toByte()
        blob.value = Base64.getEncoder().encodeToString(bytes)
        assertNull(store.load())
        assertNull(blob.value)
    }

    @Test
    fun blobFromAnotherKeyReadsAsSignedOut() {
        val blob = MemoryBlob()
        EncryptedTokenStore(blob, TokenCipher({ key })).save(tokens)
        val otherKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        assertNull(EncryptedTokenStore(blob, TokenCipher({ otherKey })).load())
    }

    @Test
    fun garbageBlobReadsAsSignedOut() {
        val blob = MemoryBlob().apply { value = "%%%not-base64" }
        assertNull(EncryptedTokenStore(blob, TokenCipher({ key })).load())
    }

    private class MemoryBlob : BlobStorage {
        var value: String? = null

        override fun read(): String? = value

        override fun write(value: String) {
            this.value = value
        }

        override fun delete() {
            value = null
        }
    }
}
