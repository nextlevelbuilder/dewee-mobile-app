package com.nextlevelbuilder.dewee.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

private fun Map<String, Long>.color(name: String): Color = Color(getValue(name))

private fun scheme(tokens: Map<String, Long>, dark: Boolean): ColorScheme {
    val base = if (dark) darkColorScheme() else lightColorScheme()
    return base.copy(
        primary = tokens.color("accent"),
        onPrimary = tokens.color("accentContrast"),
        primaryContainer = tokens.color("accentSoft"),
        onPrimaryContainer = tokens.color("accentInk"),
        secondaryContainer = tokens.color("accentSoft"),
        onSecondaryContainer = tokens.color("accentInk"),
        background = tokens.color("paper"),
        onBackground = tokens.color("ink"),
        surface = tokens.color("paper"),
        onSurface = tokens.color("ink"),
        surfaceVariant = tokens.color("paper2"),
        onSurfaceVariant = tokens.color("ink2"),
        surfaceContainer = tokens.color("paper2"),
        surfaceContainerHigh = tokens.color("surface"),
        outline = tokens.color("ink3"),
        outlineVariant = tokens.color("rule"),
        error = tokens.color("danger"),
        errorContainer = tokens.color("dangerSoft"),
    )
}

/** The red of the Inbox count, the one place that uses it: something waits for this person. */
@Immutable
data class AttentionColors(val container: Color, val content: Color)

val LocalAttentionColors = staticCompositionLocalOf { attention(DeweePalette.light) }

private fun attention(tokens: Map<String, Long>) = AttentionColors(tokens.color("seal"), tokens.color("accentContrast"))

/** Material 3 with Dewee tokens; typography stays in sp so system font scaling applies. */
@Composable
fun DeweeTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val tokens = if (darkTheme) DeweePalette.dark else DeweePalette.light
    CompositionLocalProvider(LocalAttentionColors provides attention(tokens)) {
        MaterialTheme(colorScheme = scheme(tokens, dark = darkTheme), content = content)
    }
}
