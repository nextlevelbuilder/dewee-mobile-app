package com.nextlevelbuilder.dewee.auth

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/**
 * Device wiring for [EncryptedTokenStore]: an AES key generated inside the Android Keystore
 * (non-exportable) and a private SharedPreferences file excluded from backup by the manifest.
 * Only exercised on a device; the crypto and store logic is unit-tested through [TokenCipher].
 */
object AndroidTokenStorage {
    private const val KEYSTORE = "AndroidKeyStore"
    private const val KEY_ALIAS = "dewee.session.tokens.v1"
    private const val PREFS = "dewee_session"
    private const val SLOT = "tokens"

    fun create(context: Context): TokenStore {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return EncryptedTokenStore(PreferencesBlob(prefs), TokenCipher(::keystoreKey))
    }

    @Synchronized
    private fun keystoreKey(): SecretKey {
        val keyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(false)
                .build(),
        )
        return generator.generateKey()
    }

    private class PreferencesBlob(private val prefs: SharedPreferences) : BlobStorage {
        override fun read(): String? = prefs.getString(SLOT, null)

        override fun write(value: String) {
            check(prefs.edit().putString(SLOT, value).commit()) { "Could not persist the session." }
        }

        override fun delete() {
            prefs.edit().remove(SLOT).commit()
        }
    }
}
