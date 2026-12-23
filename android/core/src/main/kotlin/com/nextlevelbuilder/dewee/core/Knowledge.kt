package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** One document. [content] is served with a single document only. */
@Serializable
data class KnowledgeDocument(
    val id: String,
    val title: String = "",
    val path: String = "",
    @SerialName("doc_type") val docType: String = "",
    val scope: String = "",
    val summary: String = "",
    @SerialName("created_at") val createdAt: String = "",
    @SerialName("updated_at") val updatedAt: String = "",
    val content: String? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }

    val displayTitle: String
        get() = title.ifBlank { path.substringAfterLast('/') }
}

enum class KnowledgeFilter(override val wire: String) : WireValue {
    SHARED("shared"),
    TEAM("team"),
    PERSONAL("personal"),
}

/** [nextCursor] belongs to the filter and page size it came with; it is sent back unchanged with both. */
@Serializable
data class KnowledgeDocumentList(
    val documents: List<KnowledgeDocument>,
    @SerialName("next_cursor") val nextCursor: String? = null,
)

@Serializable
data class KnowledgeDocumentEnvelope(val document: KnowledgeDocument)

@Serializable
data class KnowledgeEntity(
    val id: String,
    val name: String = "",
    @SerialName("entity_type") val entityType: String = "",
    val description: String = "",
    val confidence: Double? = null,
) {
    init {
        require(id.isNotEmpty()) { "id is empty" }
    }
}

@Serializable
data class KnowledgeEntityList(val entities: List<KnowledgeEntity>)

@Serializable
data class KnowledgeHit(
    val document: KnowledgeDocument,
    val score: Double,
)

@Serializable
data class KnowledgeSearchResults(val results: List<KnowledgeHit>)

/** Body of `POST /knowledge/search`. */
@Serializable
data class KnowledgeQuery(
    val query: String,
    val limit: Int? = null,
) {
    init {
        require(query == query.trim() && TextRules.codePoints(query) in 1..500 && !TextRules.hasLoneSurrogate(query)) {
            "query is malformed"
        }
        require(limit == null || limit in 1..50) { "limit is out of range" }
    }

    companion object {
        /** The query a person typed, or null while there is nothing to search for. */
        fun of(text: String, limit: Int? = null): KnowledgeQuery? {
            val query = text.trim()
            val sendable = TextRules.codePoints(query) in 1..500 && !TextRules.hasLoneSurrogate(query)
            return if (sendable) KnowledgeQuery(query, limit) else null
        }
    }
}
