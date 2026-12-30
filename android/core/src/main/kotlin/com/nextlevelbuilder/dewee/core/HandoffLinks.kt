package com.nextlevelbuilder.dewee.core

import java.net.URI
import java.net.URISyntaxException

/**
 * Which links a server may hand a person to. A sign-in page is opened in the system browser only
 * when it is https, names nobody before the host, and is on the host that answer has to come from.
 */
object HandoffLinks {
    /** The console page of a connector: on the signed-in server, or on the console origin `/meta` advertises. */
    fun isConsole(url: String, serverHost: String, consoleOrigin: String?): Boolean {
        val link = https(url) ?: return false
        if (link.host.equals(serverHost, ignoreCase = true) && port(link) == 443) return true
        val console = consoleOrigin?.let(::https) ?: return false
        return link.host.equals(console.host, ignoreCase = true) && port(link) == port(console)
    }

    fun isGoogleSignIn(url: String): Boolean = https(url)?.let { it.host == "accounts.google.com" && port(it) == 443 } == true

    /** The Gateway's own picker page, on its public origin. */
    fun isSheetPicker(url: String): Boolean = https(url)?.let { it.path == "/v1/integrations/google/picker" && it.query == null } == true

    private fun https(url: String): URI? = try {
        URI(url).takeIf { it.scheme == "https" && it.userInfo == null && !it.host.isNullOrEmpty() }
    } catch (_: URISyntaxException) {
        null
    }

    private fun port(uri: URI): Int = if (uri.port == -1) 443 else uri.port
}
