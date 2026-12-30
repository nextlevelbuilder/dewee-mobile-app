package com.nextlevelbuilder.dewee.core

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.text.BreakIterator
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.listSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder

enum class ChatFileKind(override val wire: String) : WireValue {
    IMAGE("image"),
    VIDEO("video"),
    AUDIO("audio"),
    DOCUMENT("document"),

    /** Shown like a document, never previewed. */
    UNKNOWN("unknown"),
}

object ChatFileKindSerializer :
    OpenEnumSerializer<ChatFileKind>("ChatFileKind", ChatFileKind.entries, ChatFileKind.UNKNOWN)

/** A file an agent delivered. [path] opens it through `chat/files/open`, in the session it was delivered in. */
@Serializable
data class ChatFileRef(
    val path: String,
    val filename: String,
    @SerialName("mime_type") val mimeType: String,
    @Serializable(with = ChatFileKindSerializer::class) val kind: ChatFileKind,
    val size: Long? = null,
) {
    /** The path to ask for, or null when nothing safe can be opened. */
    val openablePath: String?
        get() = ChatFiles.deliveredPath(path)

    /** A name that is safe to show and to save under. */
    val safeFileName: String
        get() = ChatFiles.safeFileName(filename)
}

/**
 * A file the person attached to their own message. It opens only through [path], a sealed
 * reference the server sends while it kept a copy and lets attachments be read back.
 */
@Serializable
data class ChatAttachment(
    @SerialName("mime_type") val mimeType: String,
    @Serializable(with = ChatFileKindSerializer::class) val kind: ChatFileKind,
    val filename: String? = null,
    val size: Long? = null,
    val path: String? = null,
) {
    val safeFileName: String
        get() = ChatFiles.safeFileName(filename.orEmpty())

    /** What `chat/files/open` is asked for, in the same chat; null when the file can't be read back. */
    val openable: ChatFileRef?
        get() = path?.takeIf(ChatFiles::isFilePath)?.let { ChatFileRef(it, safeFileName, mimeType, kind, size) }
}

/** `POST /chat/media`: the reference to an uploaded file, to send with the next message. */
@Serializable
data class ChatMediaRef(
    val path: String,
    val filename: String,
    @SerialName("mime_type") val mimeType: String? = null,
) {
    init {
        require(ChatFiles.isReferenceText(path, ChatFiles.PATH_MAX)) { "path is malformed" }
        require(ChatFiles.isFileName(filename)) { "filename is malformed" }
        require(mimeType.isNullOrEmpty() || ChatFiles.isReferenceText(mimeType, ChatFiles.MEDIA_TYPE_MAX)) { "mime_type is malformed" }
    }
}

/** Reads the rows it can: one malformed file never hides the message that carries it. */
internal open class ReadableListSerializer<T>(private val element: KSerializer<T>) : KSerializer<List<T>> {
    override val descriptor: SerialDescriptor = listSerialDescriptor(element.descriptor)

    override fun deserialize(decoder: Decoder): List<T> {
        val json = decoder as? JsonDecoder ?: throw SerializationException("only JSON is supported")
        val rows = json.decodeJsonElement() as? JsonArray ?: return emptyList()
        return rows.mapNotNull {
            try {
                json.json.decodeFromJsonElement(element, it)
            } catch (_: IllegalArgumentException) {
                null
            }
        }
    }

    override fun serialize(encoder: Encoder, value: List<T>) = ListSerializer(element).serialize(encoder, value)
}

internal object ChatFileRefsSerializer : ReadableListSerializer<ChatFileRef>(ChatFileRef.serializer())

internal object ChatAttachmentsSerializer : ReadableListSerializer<ChatAttachment>(ChatAttachment.serializer())

/** Bounds and safety rules of chat files, both ways. The relay enforces its own. */
object ChatFiles {
    const val MAX_UPLOAD_BYTES = 10L * 1024 * 1024
    const val MAX_UPLOADS_PER_MESSAGE = 10
    const val MAX_FILES_PER_MESSAGE = 20
    const val MAX_DOWNLOAD_BYTES = 50L * 1024 * 1024
    const val MAX_INLINE_IMAGE_BYTES = 10L * 1024 * 1024
    const val FILE_NAME_MAX = 255
    const val PATH_MAX = 1024
    const val MEDIA_TYPE_MAX = 127
    private const val EXTENSION_MAX = 16
    private const val FALLBACK_NAME = "file"
    private const val FILE_ROUTE = "/v1/files/"
    private val SIGNED_ROUTE = Regex("/v1/(files|media)/[^\\t\\n\\u000c\\r )\"'<>]+")
    private val SIGNED_TOKEN = Regex("([?&])ft=[\\w.-]*(&?)")

    /** Types whose bytes stay inert when another app opens them. */
    private val PASSIVE_TYPES = setOf(
        "image/png", "image/jpeg", "image/gif", "image/webp", "application/pdf",
        "text/plain", "text/markdown", "text/csv",
    )
    private const val OPAQUE_TYPE = "application/octet-stream"

    fun isUploadSize(bytes: Long): Boolean = bytes in 1..MAX_UPLOAD_BYTES

    internal fun isReferenceText(value: String, max: Int): Boolean =
        value.length in 1..max && value.none(TextRules::isControl)

    /** Characters that hide or reorder what a person reads, or that name a folder. Joiners stay: words need them. */
    private fun isUnsafeInName(codePoint: Int): Boolean =
        codePoint < 0x20 || codePoint in 0x7F..0x9F || codePoint == '/'.code || codePoint == '\\'.code ||
            codePoint == 0xAD || codePoint == 0x61C || codePoint == 0x180E || codePoint == 0x200B ||
            codePoint == 0x200E || codePoint == 0x200F || codePoint in 0x202A..0x202E ||
            codePoint in 0x2060..0x2064 || codePoint in 0x2066..0x206F || codePoint == 0xFEFF ||
            codePoint in 0xFFF9..0xFFFB || codePoint == 0xE0001 || codePoint in 0xE0020..0xE007F

    /** Whether [name] can be sent as it is. */
    fun isFileName(name: String): Boolean =
        name.length in 1..FILE_NAME_MAX && name == name.trim() && name != "." && name != ".." &&
            name.codePoints().noneMatch(::isUnsafeInName)

    /** The last part of [name] without unsafe characters, short enough to save, its extension kept. */
    fun safeFileName(name: String): String {
        val last = name.substringAfterLast('/').substringAfterLast('\\')
        val clean = StringBuilder().apply {
            last.codePoints().forEach { if (!isUnsafeInName(it)) appendCodePoint(it) }
        }.toString().trim()
        if (clean.isEmpty() || clean == "." || clean == "..") return FALLBACK_NAME
        if (clean.length <= FILE_NAME_MAX) return clean
        val dot = clean.lastIndexOf('.')
        val extension = if (dot > 0 && clean.length - dot <= EXTENSION_MAX) clean.substring(dot) else ""
        val stem = clean.substring(0, clean.length - extension.length)
        return cutAtCharacter(stem, FILE_NAME_MAX - extension.length).trimEnd() + extension
    }

    private fun cutAtCharacter(text: String, max: Int): String {
        if (text.length <= max) return text
        val characters = BreakIterator.getCharacterInstance().apply { setText(text) }
        return text.substring(0, characters.preceding(max + 1).coerceAtLeast(0))
    }

    /** Whether [path] is a delivered file's path in the one form the relay opens. */
    fun isFilePath(path: String): Boolean {
        if (path.length > PATH_MAX || !path.startsWith(FILE_ROUTE) || path.length == FILE_ROUTE.length) return false
        if (!isPlainPath(path, allowSpace = false) || path.any { it == '?' || it == '#' }) return false
        val decoded = percentDecode(path) ?: return false
        return isPlainPath(decoded, allowSpace = true) && decoded.count { it == '/' } == path.count { it == '/' }
    }

    private fun isPlainPath(path: String, allowSpace: Boolean): Boolean =
        ".." !in path && "//" !in path && '\\' !in path && (allowSpace || ' ' !in path) &&
            path.none(TextRules::isControl) && !TextRules.hasLoneSurrogate(path)

    /** Drops the signed `ft=` token from every file link in [text], so it is never shown, copied or sent. */
    fun withoutFileTokens(text: String): String = SIGNED_ROUTE.replace(text) { link ->
        SIGNED_TOKEN.replace(link.value) { if (it.groupValues[2].isEmpty()) "" else it.groupValues[1] }
    }

    /** The openable path of a delivered file, or null. */
    fun deliveredPath(path: String): String? {
        val bare = withoutFileTokens(path).substringBefore('?').substringBefore('#')
        if (isFilePath(bare)) return bare
        if (!bare.startsWith(FILE_ROUTE) || '%' in bare || TextRules.hasLoneSurrogate(bare)) return null
        return bare.split('/').joinToString("/", transform = ::percentEncode).takeIf(::isFilePath)
    }

    /** The name a delivered file is saved under when the answer names none. */
    fun nameFromPath(path: String): String = safeFileName((percentDecode(path) ?: path).substringAfterLast('/'))

    /** The file name of a `Content-Disposition` header, made safe; [fallback] when it has none. */
    fun nameFromDisposition(header: String?, fallback: String): String {
        val value = header.orEmpty()
        val extended = Regex("filename\\*\\s*=\\s*UTF-8''([^;]+)", RegexOption.IGNORE_CASE).find(value)
            ?.let { percentDecode(it.groupValues[1].trim()) }
        val quoted = extended ?: Regex("filename\\s*=\\s*\"((?:[^\"\\\\]|\\\\.)*)\"", RegexOption.IGNORE_CASE).find(value)
            ?.groupValues?.get(1)?.replace(Regex("\\\\(.)"), "$1")
        return safeFileName(if (quoted.isNullOrBlank()) fallback else quoted)
    }

    /** The type a file may be opened as: a passive one, or opaque bytes. */
    fun safeContentType(header: String?): String {
        val type = header.orEmpty().substringBefore(';').trim().lowercase()
        return when {
            type !in PASSIVE_TYPES -> OPAQUE_TYPE
            type.startsWith("text/") -> "$type; charset=utf-8"
            else -> type
        }
    }

    /** The image type the bytes really have; null means the file is not shown inline. */
    fun inlineImageType(bytes: ByteArray): String? = when {
        bytes.size > MAX_INLINE_IMAGE_BYTES -> null
        bytes.startsWith(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A) -> "image/png"
        bytes.startsWith(0xFF, 0xD8, 0xFF) -> "image/jpeg"
        bytes.startsWith(0x47, 0x49, 0x46, 0x38) && bytes.size > 5 &&
            (bytes[4] == '7'.code.toByte() || bytes[4] == '9'.code.toByte()) && bytes[5] == 'a'.code.toByte() -> "image/gif"
        bytes.startsWith(0x52, 0x49, 0x46, 0x46) && bytes.size >= 12 &&
            bytes.copyOfRange(8, 12).startsWith(0x57, 0x45, 0x42, 0x50) -> "image/webp"
        else -> null
    }

    private fun ByteArray.startsWith(vararg prefix: Int): Boolean =
        size >= prefix.size && prefix.indices.all { this[it] == prefix[it].toByte() }
}

private const val HEX = "0123456789ABCDEF"

/** Encodes every byte outside `A-Za-z0-9-._~`. */
internal fun percentEncode(text: String): String = buildString {
    for (byte in text.toByteArray(Charsets.UTF_8)) {
        val char = byte.toInt().toChar()
        if (char in 'A'..'Z' || char in 'a'..'z' || char in '0'..'9' || char in "-._~") {
            append(char)
        } else {
            append('%').append(HEX[(byte.toInt() shr 4) and 0xF]).append(HEX[byte.toInt() and 0xF])
        }
    }
}

/** Strict UTF-8 percent decoding; null for a bare `%` or bytes that are not UTF-8. */
internal fun percentDecode(text: String): String? {
    val bytes = ByteArrayOutputStream(text.length)
    var index = 0
    while (index < text.length) {
        if (text[index] == '%') {
            val high = text.getOrNull(index + 1)?.digitToIntOrNull(16) ?: return null
            val low = text.getOrNull(index + 2)?.digitToIntOrNull(16) ?: return null
            bytes.write(high * 16 + low)
            index += 3
        } else {
            val next = text.indexOf('%', index).let { if (it < 0) text.length else it }
            bytes.write(text.substring(index, next).toByteArray(Charsets.UTF_8))
            index = next
        }
    }
    return try {
        Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
    } catch (_: CharacterCodingException) {
        null
    }
}
