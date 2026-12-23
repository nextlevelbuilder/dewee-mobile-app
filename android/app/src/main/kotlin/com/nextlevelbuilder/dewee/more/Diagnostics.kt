package com.nextlevelbuilder.dewee.more

/**
 * What a person can copy into a support request. It names the app, the system and the server, and
 * never an account, a workspace, a message, an address with a path, or a credential. The copied
 * text is English in every language, because the support team reads it.
 */
data class Diagnostics(
    val appVersion: String,
    val versionCode: Int,
    val androidVersion: String,
    val apiLevel: Int,
    val serverHost: String,
    /** Null while the server has not answered. */
    val contractVersion: String?,
    val isSignedIn: Boolean,
) {
    fun text(): String = listOf(
        "Dewee for Android $appVersion ($versionCode)",
        "Android $androidVersion (API $apiLevel)",
        "Server: $serverHost",
        "Contract: ${contractVersion ?: "not reached"}",
        "Signed in: ${if (isSignedIn) "yes" else "no"}",
    ).joinToString("\n")
}
