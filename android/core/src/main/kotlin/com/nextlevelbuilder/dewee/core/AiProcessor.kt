package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/**
 * Who the workspace's Super Agent sends data to, as names for the consent screen. It is only ever
 * what the Gateway said: without a name there is no processor to show, and none is guessed.
 */
data class AiProcessor(
    val name: String,
    /** Who gets the data when [name] cannot answer. */
    val fallbackNames: List<String>,
    /** Data can also go to a provider the answer cannot name, so the names are not the whole list. */
    val otherProviders: Boolean = false,
) {
    internal companion object {
        /** Null when the server named nobody, or named someone in a way this build cannot read. */
        fun read(wire: JsonElement?): AiProcessor? {
            val processor = wire as? JsonObject ?: return null
            val name = processor.text("name").trim().ifEmpty { return null }
            val fallbacks = processor.texts("fallback_names").map { it.trim() }.filter { it.isNotEmpty() && it != name }.distinct()
            val others = processor["other_providers"]
            // Anything but a plain absence or "false" is read as "there are others": never claim the list is complete.
            val hasOthers = others != null && others !is JsonNull && (others as? JsonPrimitive)?.booleanOrNull != false
            return AiProcessor(name, fallbacks, hasOthers)
        }
    }
}
