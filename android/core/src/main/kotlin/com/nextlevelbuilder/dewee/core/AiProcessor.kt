package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/**
 * Who the workspace's Super Agent sends data to, as names for the consent screen. It is only ever
 * what the Gateway said: without a name there is no processor to show, and none is guessed.
 */
data class AiProcessor(
    val name: String,
    /** Who gets the data when [name] cannot answer. */
    val fallbackNames: List<String>,
) {
    internal companion object {
        /** Null when the server named nobody, or named someone in a way this build cannot read. */
        fun read(wire: JsonElement?): AiProcessor? {
            val processor = wire as? JsonObject ?: return null
            val name = processor.text("name").trim().ifEmpty { return null }
            val fallbacks = processor.texts("fallback_names").map { it.trim() }.filter { it.isNotEmpty() && it != name }.distinct()
            return AiProcessor(name, fallbacks)
        }
    }
}
