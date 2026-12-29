package com.nextlevelbuilder.dewee.core

import java.io.File
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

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
    private data class Index(
        val synthetic: Boolean,
        val fixtures: List<Entry>,
        @SerialName("relay_fixtures") val relayFixtures: List<Entry>,
        @SerialName("upstream_fixtures") val upstreamFixtures: List<Entry>,
        @SerialName("staged_fixtures") val stagedFixtures: List<Entry> = emptyList(),
    )

    /** An upstream fixture wraps the answer in `body`. */
    @Serializable
    private data class Upstream(val body: JsonObject)

    val dir: File by lazy {
        File(requireNotNull(System.getProperty("dewee.conformanceDir")) { "dewee.conformanceDir is not set" })
    }

    private val index: Index by lazy {
        RelayJson.json.decodeFromString(Index.serializer(), File(dir, "index.json").readText())
            .also { check(it.synthetic) { "The golden suite must be marked synthetic." } }
    }

    /** Sign-in, workspace and chat answers. */
    val entries: List<Entry> by lazy { index.fixtures }

    /** Answers of the inbox, work, account and other workspace routes. */
    val relayEntries: List<Entry> by lazy { index.relayFixtures }

    /** Copies of the fixtures the relay itself publishes; read them with [readUpstream]. */
    val upstreamEntries: List<Entry> by lazy { index.upstreamFixtures }

    /** Fixtures of routes that are not yet released; each feature's own test decodes them. */
    val stagedEntries: List<Entry> by lazy { index.stagedFixtures }

    /** The answer itself, whether the fixture wraps it or not. */
    fun readStaged(entry: Entry): String =
        if (entry.file.startsWith("fixtures/upstream/")) readUpstream(entry).toString() else read(entry)

    fun readUpstream(entry: Entry): JsonObject = RelayJson.json.decodeFromString(Upstream.serializer(), read(entry)).body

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
