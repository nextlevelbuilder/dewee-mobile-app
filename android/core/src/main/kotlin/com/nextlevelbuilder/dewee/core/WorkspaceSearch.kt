package com.nextlevelbuilder.dewee.core

import java.text.Normalizer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Where `POST /search` looks, in the order the relay and the screens use. */
enum class SearchScope(override val wire: String) : WireValue {
    KNOWLEDGE("knowledge"),
    TASKS("tasks"),
    TEAM_TASKS("team_tasks"),
    AGENTS("agents"),

    /** A place this build does not know. Its results are not shown, and it is never asked for. */
    UNKNOWN("unknown"),
    ;

    companion object {
        val SEARCHABLE: List<SearchScope> = entries - UNKNOWN
    }
}

object SearchScopeSerializer :
    OpenEnumSerializer<SearchScope>("SearchScope", SearchScope.entries, SearchScope.UNKNOWN)

enum class SearchSectionStatus(override val wire: String) : WireValue {
    OK("ok"),
    PARTIAL("partial"),
    FORBIDDEN("forbidden"),
    OFF("off"),
    TIMEOUT("timeout"),
    ERROR("error"),
    ;

    val hasResults: Boolean
        get() = this == OK || this == PARTIAL
}

/** A status this build does not know counts as a failed section, never as an empty one. */
object SearchSectionStatusSerializer :
    OpenEnumSerializer<SearchSectionStatus>("SearchSectionStatus", SearchSectionStatus.entries, SearchSectionStatus.ERROR)

/** Body of `POST /search`. A cursor continues exactly one scope. */
@Serializable
data class WorkspaceSearchQuery(
    val q: String,
    val scopes: List<@Serializable(with = SearchScopeSerializer::class) SearchScope>? = null,
    val limit: Int? = null,
    val cursor: String? = null,
) {
    init {
        require(isQuery(q)) { "q is malformed" }
        require(scopes == null || (scopes.isNotEmpty() && scopes == SearchScope.SEARCHABLE.filter { it in scopes })) {
            "scopes are not in the fixed order"
        }
        require(limit == null || limit in 1..50) { "limit is out of range" }
        require(cursor == null || (cursor.length in 1..512 && scopes?.size == 1)) { "cursor needs exactly one scope" }
    }

    companion object {
        /** The search a person typed, or null while it is too short, too long or not text. */
        fun of(
            text: String,
            scopes: Set<SearchScope> = SearchScope.SEARCHABLE.toSet(),
            limit: Int? = null,
            cursor: String? = null,
        ): WorkspaceSearchQuery? {
            val query = Normalizer.normalize(text, Normalizer.Form.NFC).trim()
            val ordered = SearchScope.SEARCHABLE.filter { it in scopes }
            return if (isQuery(query) && ordered.isNotEmpty()) WorkspaceSearchQuery(query, ordered, limit, cursor) else null
        }

        private fun isQuery(q: String): Boolean =
            q == q.trim() && TextRules.codePoints(q) in 2..200 && !TextRules.hasLoneSurrogate(q)
    }
}

@Serializable
data class SearchSegment(
    val text: String,
    val match: Boolean,
) {
    /** The text without characters that hide or reorder it; line breaks become spaces. */
    val readable: SearchSegment
        get() = copy(text = readableText(text))
}

@Serializable
data class SearchHit(
    val id: String,
    val kind: String,
    val title: List<SearchSegment>,
    @SerialName("updated_at") val updatedAt: String,
    val snippet: List<SearchSegment> = emptyList(),
    val open: Map<String, String> = emptyMap(),
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    /** The id as the routes that open an item take it: a UUID. */
    private val itemId: String?
        get() = id.takeIf(WorkIds::isUuid)

    /** Where the hit leads, or null when this build cannot open it. */
    val target: SearchTarget?
        get() = when (kind) {
            "knowledge_document", "knowledge" -> itemId?.let(SearchTarget::Document)
            "task" -> itemId?.let(SearchTarget::Task)
            "team_task" -> itemId?.let { task ->
                open["team_id"]?.takeIf(WorkIds::isUuid)?.let { SearchTarget.TeamTask(it, task) }
            }
            "agent" -> open["agent_key"]?.takeIf(AgentKeys::isValid)?.let(SearchTarget::Agent)
            else -> null
        }
}

sealed interface SearchTarget {
    data class Document(val id: String) : SearchTarget

    data class Task(val id: String) : SearchTarget

    data class TeamTask(val teamId: String, val id: String) : SearchTarget

    data class Agent(val key: String) : SearchTarget
}

@Serializable
data class SearchSection(
    @Serializable(with = SearchScopeSerializer::class) val scope: SearchScope,
    @Serializable(with = SearchSectionStatusSerializer::class) val status: SearchSectionStatus,
    val total: WireCount,
    @SerialName("total_capped") val totalCapped: Boolean,
    val results: List<SearchHit>,
    @SerialName("next_cursor") val nextCursor: String? = null,
)

@Serializable
data class WorkspaceSearchResults(val sections: List<SearchSection>) {
    /**
     * The sections a screen shows: known scopes, each once, with readable text. A section that did
     * not answer holds no hits, and a forbidden one does not even say how many there are.
     */
    fun shown(): List<SearchSection> = sections
        .filter { it.scope != SearchScope.UNKNOWN }
        .distinctBy { it.scope }
        .map { section ->
            if (!section.status.hasResults) {
                val total = if (section.status == SearchSectionStatus.FORBIDDEN) 0 else section.total
                return@map section.copy(total = total, results = emptyList(), nextCursor = null)
            }
            val hits = section.results
                .map { hit -> hit.copy(title = hit.title.map { it.readable }, snippet = hit.snippet.map { it.readable }) }
                .filter { hit -> hit.title.any { it.text.isNotBlank() } }
            section.copy(results = hits)
        }
}

private fun readableText(text: String): String = buildString(text.length) {
    text.codePoints().forEach { codePoint ->
        when {
            codePoint < 0x20 || codePoint in 0x7F..0x9F -> append(' ')
            codePoint == 0x200E || codePoint == 0x200F || codePoint == 0x61C || codePoint == 0xAD ||
                codePoint == 0x200B || codePoint == 0xFEFF || codePoint in 0x202A..0x202E ||
                codePoint in 0x2060..0x206F -> Unit
            else -> appendCodePoint(codePoint)
        }
    }
}
