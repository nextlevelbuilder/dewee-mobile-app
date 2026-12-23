package com.nextlevelbuilder.dewee.core

/** A chat's session key. It is opaque and holds `:`, so it is checked and encoded before it names a route. */
object SessionKeys {
    private const val MAX_CODE_POINTS = 512

    fun isValid(key: String): Boolean =
        key.isNotEmpty() && TextRules.codePoints(key) <= MAX_CODE_POINTS && key != "." && key != ".." &&
            key.none { it == '/' || it == '\\' || TextRules.isControl(it) } &&
            !TextRules.hasLoneSurrogate(key) && !hasBarePercent(key)

    /** One path segment for [key]. A server that decodes once reads back exactly the same key. */
    fun pathSegment(key: String): String {
        require(isValid(key)) { "session_key is malformed" }
        return percentEncode(key)
    }

    private fun hasBarePercent(key: String): Boolean = key.indices.any { index ->
        key[index] == '%' && (1..2).any { key.getOrNull(index + it)?.digitToIntOrNull(16) == null }
    }
}

object AgentKeys {
    private val AGENT_KEY = Regex("^[a-z0-9][a-z0-9_-]{0,63}$")

    fun isValid(key: String): Boolean = AGENT_KEY.matches(key)
}
