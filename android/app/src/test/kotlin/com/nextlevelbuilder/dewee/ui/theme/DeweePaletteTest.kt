package com.nextlevelbuilder.dewee.ui.theme

import com.nextlevelbuilder.dewee.core.RelayJson
import java.io.File
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test

/** Guards against a hand fork of the shared design tokens. */
class DeweePaletteTest {
    private val colors: JsonObject = RelayJson.json
        .parseToJsonElement(File(requireNotNull(System.getProperty("dewee.designTokens"))).readText())
        .jsonObject.getValue("color").jsonObject

    @Test
    fun lightPaletteMatchesSharedTokens() = assertMatches("light", DeweePalette.light)

    @Test
    fun darkPaletteMatchesSharedTokens() = assertMatches("dark", DeweePalette.dark)

    private fun assertMatches(theme: String, palette: Map<String, Long>) {
        val tokens = colors.getValue(theme).jsonObject
        palette.forEach { (name, argb) ->
            val hex = tokens.getValue(name).jsonObject.getValue("\$value").jsonPrimitive.content
            val expected = 0xFF000000 or hex.removePrefix("#").toLong(16)
            assertEquals("$theme.$name", expected, argb)
        }
    }
}
