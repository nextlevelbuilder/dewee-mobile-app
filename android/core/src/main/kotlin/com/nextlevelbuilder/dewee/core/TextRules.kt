package com.nextlevelbuilder.dewee.core

import java.time.Instant
import java.time.OffsetDateTime
import java.time.format.DateTimeParseException
import java.util.UUID

/** Checks on text a person or a server supplies, before it goes into a request. */
internal object TextRules {
    fun codePoints(text: String): Int = text.codePointCount(0, text.length)

    /** A surrogate without its partner has no UTF-8 form, so the server would read other text. */
    fun hasLoneSurrogate(text: String): Boolean {
        var index = 0
        while (index < text.length) {
            val char = text[index]
            if (char.isHighSurrogate() && index + 1 < text.length && text[index + 1].isLowSurrogate()) {
                index += 2
                continue
            }
            if (char.isSurrogate()) return true
            index++
        }
        return false
    }

    /** C0, DEL and C1. */
    fun isControl(char: Char): Boolean = char.code < 0x20 || char.code in 0x7F..0x9F

    /** Text a person typed over one or more lines: trimmed, bounded, no control characters but line breaks and tabs. */
    fun paragraph(text: String, maxCodePoints: Int): String? {
        val trimmed = text.trim()
        val readable = trimmed.none { isControl(it) && it != '\n' && it != '\r' && it != '\t' } && !hasLoneSurrogate(trimmed)
        return trimmed.takeIf { it.isNotEmpty() && readable && codePoints(it) <= maxCodePoints }
    }

    fun isPrintableAscii(text: String, max: Int): Boolean = text.length in 1..max && text.all { it in '!'..'~' }
}

/** The relay's ISO times; empty or unreadable text is an unset time. */
fun wireInstantOrNull(text: String?): Instant? {
    if (text.isNullOrEmpty() || text.length > 64) return null
    return try {
        OffsetDateTime.parse(text).toInstant()
    } catch (_: DateTimeParseException) {
        null
    }
}

/**
 * The key of one confirmed write. The caller makes it once, when the person confirms, and sends
 * the same key again for every retry of that write, so a repeat never acts twice.
 */
@JvmInline
value class IdempotencyKey(val value: String) {
    init {
        require(TextRules.isPrintableAscii(value, 128)) { "idempotency key is malformed" }
    }

    companion object {
        fun create(): IdempotencyKey = IdempotencyKey(UUID.randomUUID().toString())
    }
}
