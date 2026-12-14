package com.nextlevelbuilder.dewee.core

import java.io.File
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Reads the shared golden suite (`tests/conformance/index.json`) in place; the build passes its
 * directory as the `dewee.conformanceDir` system property. Neither platform keeps a copy.
 */
object ConformanceSuite {
    @Serializable
    data class Entry(
        val file: String,
        val route: String,
        val schema: String,
        val expect: String,
        @SerialName("expect_error") val expectError: String? = null,
        val case: String,
    ) {
        val accepted: Boolean
            get() = expect == "accept"
    }

    @Serializable
    private data class Index(val synthetic: Boolean, val fixtures: List<Entry>)

    val dir: File by lazy {
        File(requireNotNull(System.getProperty("dewee.conformanceDir")) { "dewee.conformanceDir is not set" })
    }

    val entries: List<Entry> by lazy {
        val index = RelayJson.json.decodeFromString(Index.serializer(), File(dir, "index.json").readText())
        check(index.synthetic) { "The golden suite must be marked synthetic." }
        index.fixtures
    }

    fun read(entry: Entry): String = File(dir, entry.file).readText()

    fun read(file: String): String = File(dir, file).readText()

    /**
     * The field (or stream condition) the shared validator blames in `expect_error`, so a platform
     * test can prove the same guard rejected the fixture, e.g. `console_origin` for
     * `$.console_origin: does not match`.
     */
    fun blamedField(expectError: String): String {
        Regex("missing required '([^']+)'").find(expectError)?.let { return it.groupValues[1] }
        if (expectError.startsWith("stream does not end with")) return "stream does not end with"
        val path = expectError.substringBefore(":")
        val rest = expectError.substringAfter(": ", "").trim()
        val last = path.substringAfterLast(')').substringAfterLast('.').substringBefore('[')
        return if (last.isEmpty() || last == "$") rest else last
    }

    /** Whether [message] names [field] as a whole word, so `id` never matches inside `invalid`. */
    fun blames(message: String, field: String): Boolean =
        Regex("(^|[^A-Za-z0-9_])${Regex.escape(field)}([^A-Za-z0-9_]|$)").containsMatchIn(message)
}
