package com.nextlevelbuilder.dewee.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The setup card fixtures of the golden suite, and what of a card can be answered. */
class SetupActionsConformanceTest {
    private val serializers: Map<String, KSerializer<*>> = mapOf(
        "list" to SetupActionList.serializer(),
        "respond-request" to SetupRespondRequest.serializer(),
        "respond-result" to SetupRespondResult.serializer(),
        "continuation" to SetupContinuation.serializer(),
        "conflict" to SetupActionConflictBody.serializer(),
    )

    /** A request the app writes holds nothing beyond its fields, so it is read with no leniency. */
    private val strict = Json { explicitNulls = false }

    @Test
    fun everySetupFixtureMatchesItsExpectation() {
        val entries = ConformanceSuite.stagedEntries.filter { it.schema.startsWith("schemas/actions.schema.json") }
        assertTrue("the suite has setup fixtures", entries.size >= 10)
        entries.forEach { entry ->
            val name = entry.schema.substringAfterLast('/')
            val serializer = serializers[name] ?: error("No decoder for ${entry.schema}")
            val json = if (name == "respond-request") strict else RelayJson.json
            val result = runCatching { json.decodeFromString(serializer, ConformanceSuite.readStaged(entry)) }
            if (entry.accepted) {
                result.getOrThrow()
                return@forEach
            }
            val refusal = result.exceptionOrNull() as? IllegalArgumentException
                ?: throw AssertionError("${entry.file} must be rejected: ${entry.case}")
            val blamed = ConformanceSuite.blamedField(requireNotNull(entry.expectError))
            assertTrue("${entry.file}: '${refusal.message}' should blame $blamed", ConformanceSuite.blames(refusal.message.orEmpty(), blamed))
        }
    }

    private fun payload(text: String) = RelayJson.json.decodeFromString(JsonObject.serializer(), text)

    @Test
    fun anythingUnknownInAPayloadMakesTheCardReadOnly() {
        val options = """"options":[{"id":"a","label":"A"}]"""
        assertTrue(SetupAsk.of("choice_request", payload("{$options}")) is SetupAsk.Choice)
        assertNull(SetupAsk.of("choice_request", payload("""{$options,"auto":true}""")))
        assertNull(SetupAsk.of("choice_request", payload("""{"options":[]}""")))
        assertNull(SetupAsk.of("choice_request", payload("""{"options":[{"id":"a","label":"A"},{"id":"a","label":"B"}]}""")))
        assertNull(SetupAsk.of("choice_request", payload("""{$options,"multi":"yes"}""")))
        assertNull(SetupAsk.of("future_request", payload("{}")))
        assertNull(SetupAsk.of("secret_request", payload("{}")))
    }

    @Test
    fun aCommandHidesNothingAndRunsOnlyWhenShownWhole() {
        val plain = SetupAsk.of("command_preview", payload("""{"command":["ls","-l","my file"]}""")) as SetupAsk.Command
        assertEquals("ls -l 'my file'", plain.command)
        assertTrue(plain.runnable)
        val hidden = SetupAsk.of("command_preview", payload("""{"command":["echo","a\u202Eb"]}""")) as SetupAsk.Command
        assertEquals("echo \$'a\\u202eb'", hidden.command)
        listOf(
            """{"command":["rm","x...[truncated]"]}""",
            """{"command":[]}""",
            """{"command":["ls"],"policy_outcome":"blocked"}""",
        ).forEach { assertFalse(it, (SetupAsk.of("command_preview", payload(it)) as SetupAsk.Command).runnable) }
    }

    @Test
    fun anUploadTakesWhatTheCardAccepts() {
        val ask = SetupAsk.of("upload_request", payload("""{"accept":[".csv","image/*"],"max_bytes":100}""")) as SetupAsk.Upload
        assertTrue(ask.accepts("a.CSV", null))
        assertTrue(ask.accepts("a", "image/png"))
        assertFalse(ask.accepts("a.pdf", "application/pdf"))
    }

    @Test
    fun aLastRunThatCannotBeMatchedOrReadIsAbsent() {
        fun status(lastRun: String) =
            RelayJson.json.decodeFromString(ChatSessionStatus.serializer(), """{"running":false,"run_id":null,"last_run":$lastRun}""")
        assertNull(status("""{"outcome":"completed"}""").lastRun)
        assertNull(status("""{"run_id":"r","outcome":"exploded"}""").lastRun)
        assertNull(status("null").lastRun)
        val failed = status("""{"run_id":"r","outcome":"failed","recovery_action":"new_thing"}""").lastRun!!
        assertEquals(RecoveryAction.UNKNOWN, failed.recoveryAction)
    }
}
