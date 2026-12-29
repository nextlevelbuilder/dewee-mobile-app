package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull

/** An enum constant with the exact text the relay uses for it. */
interface WireValue {
    val wire: String
}

/**
 * Reads an enum the relay may extend. A value this build does not know becomes [unknown], so one
 * new value never fails the whole answer; [unknown] must never count as usable or actionable.
 */
abstract class OpenEnumSerializer<T>(
    name: String,
    private val entries: List<T>,
    private val unknown: T,
) : KSerializer<T> where T : Enum<T>, T : WireValue {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor(name, PrimitiveKind.STRING)

    fun fromWire(value: String?): T = entries.firstOrNull { it.wire == value } ?: unknown

    override fun deserialize(decoder: Decoder): T = fromWire(decoder.decodeString())

    override fun serialize(encoder: Encoder, value: T) = encoder.encodeString(value.wire)
}

/** A count the schema types as `number`: `12` and `12.0` are the same count. */
typealias WireCount = @Serializable(with = WireCountSerializer::class) Long

object WireCountSerializer : KSerializer<Long> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("WireCount", PrimitiveKind.LONG)

    override fun deserialize(decoder: Decoder): Long {
        val json = decoder as? JsonDecoder ?: return decoder.decodeLong()
        return (json.decodeJsonElement() as? JsonPrimitive)?.wholeNumber()
            ?: throw SerializationException("expected a number")
    }

    override fun serialize(encoder: Encoder, value: Long) = encoder.encodeLong(value)
}

private fun JsonPrimitive.wholeNumber(): Long? =
    if (isString) null else longOrNull ?: doubleOrNull?.takeIf { it.isFinite() }?.toLong()

/**
 * A flag that grants or warns: only a JSON boolean reads, never the text "true". [field] names it in
 * the refusal.
 */
abstract class WireFlagSerializer(private val field: String) : KSerializer<Boolean> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("WireFlag.$field", PrimitiveKind.BOOLEAN)

    override fun deserialize(decoder: Decoder): Boolean {
        val json = decoder as? JsonDecoder ?: return decoder.decodeBoolean()
        return (json.decodeJsonElement() as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
            ?: throw SerializationException("$field is not a boolean")
    }

    override fun serialize(encoder: Encoder, value: Boolean) = encoder.encodeBoolean(value)
}

// Readers for objects the contract leaves untyped. A field of the wrong type reads as absent.

internal fun JsonObject.text(key: String): String =
    (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull.orEmpty()

internal fun JsonObject.textOrNull(key: String): String? = text(key).ifEmpty { null }

internal fun JsonObject.count(key: String): Long? = (this[key] as? JsonPrimitive)?.wholeNumber()

internal fun JsonObject.decimal(key: String): Double? =
    (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull?.takeIf { it.isFinite() }

/** Only a JSON `true` is true; anything else, including a missing field, is not. */
internal fun JsonObject.isTrue(key: String): Boolean =
    (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull == true

internal fun JsonObject.child(key: String): JsonObject? = this[key] as? JsonObject

internal fun JsonObject.texts(key: String): List<String> =
    (this[key] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content }

/** The rows of a required list. A missing list is a broken answer, never an empty one. */
internal fun JsonObject.requiredRows(key: String): JsonArray =
    requireNotNull(this[key] as? JsonArray) { "$key is not a list" }

internal fun JsonObject.requiredObject(key: String): JsonObject =
    requireNotNull(child(key)) { "$key is not an object" }

/**
 * Rows of a list whose objects the contract leaves untyped. A row this build cannot read is
 * counted in [unreadable] so a screen can say that something is missing instead of hiding it.
 */
data class ReadableRows<T>(
    val rows: List<T>,
    val unreadable: Int,
) {
    companion object {
        internal fun <T : Any> read(rows: JsonArray, parse: (JsonObject) -> T?): ReadableRows<T> {
            val read = rows.mapNotNull { row -> (row as? JsonObject)?.let(parse) }
            return ReadableRows(read, rows.size - read.size)
        }
    }
}
