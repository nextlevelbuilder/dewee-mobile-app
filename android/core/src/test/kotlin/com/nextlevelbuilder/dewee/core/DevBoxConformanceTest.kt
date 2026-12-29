package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The DevBox fixtures of the golden suite. */
class DevBoxConformanceTest {
    private val serializers: Map<String, KSerializer<*>> = mapOf(
        "list" to DevBoxList.serializer(),
        "envelope" to DevBoxEnvelope.serializer(),
        "task-list" to DevBoxTaskList.serializer(),
        "control-request" to DevBoxControlRequest.serializer(),
        "control-result" to DevBoxControlResult.serializer(),
        "control-conflict" to ErrorEnvelope.serializer(),
    )

    private val strict = Json { explicitNulls = false }

    @Test
    fun everyDevBoxFixtureMatchesItsExpectation() {
        val entries = ConformanceSuite.stagedEntries.filter { it.schema.startsWith("schemas/devboxes.schema.json") }
        assertTrue("the suite has DevBox fixtures", entries.size >= 12)
        entries.forEach { entry ->
            val name = entry.schema.substringAfterLast('/')
            val serializer = serializers[name] ?: error("No decoder for ${entry.schema}")
            val json = if (name == "control-request") strict else RelayJson.json
            val result = runCatching { json.decodeFromString(serializer, ConformanceSuite.readStaged(entry)) }
            if (entry.accepted) {
                result.getOrThrow()
                return@forEach
            }
            val refusal = result.exceptionOrNull() as? IllegalArgumentException
                ?: throw AssertionError("${entry.file} must be rejected: ${entry.case}")
            val expected = requireNotNull(entry.expectError)
            // For a wrong type the validator names the rule; the field is in the path before it.
            val blamed = ConformanceSuite.blamedField(expected)
            val field = if (blamed == "expected type") expected.substringBefore(':').substringAfterLast('.') else blamed
            assertTrue("${entry.file}: '${refusal.message}' should blame $field", ConformanceSuite.blames(refusal.message.orEmpty(), field))
        }
    }

    @Test
    fun aStateAddedLaterIsUnknown() {
        val box = RelayJson.json.decodeFromString(DevBox.serializer(), """{"id":"a","name":"x","state":"migrating","preset":"small"}""")
        assertEquals(DevBoxState.UNKNOWN, box.lifecycle)
    }
}
