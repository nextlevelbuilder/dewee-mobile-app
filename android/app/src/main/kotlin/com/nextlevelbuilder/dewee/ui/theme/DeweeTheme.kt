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

/** Every colour role a component can fall back on, so none shows a baseline Material colour. */
private fun scheme(tokens: Map<String, Long>, dark: Boolean): ColorScheme {
    val base = if (dark) darkColorScheme() else lightColorScheme()
    return base.copy(
        primary = tokens.color("accent"),
        onPrimary = tokens.color("accentContrast"),
        primaryContainer = tokens.color("accentSoft"),
        onPrimaryContainer = tokens.color("accentInk"),
        inversePrimary = tokens.color("accentSoft"),
        secondary = tokens.color("accentInk"),
        onSecondary = tokens.color("accentContrast"),
        secondaryContainer = tokens.color("accentSoft"),
        onSecondaryContainer = tokens.color("accentInk"),
        tertiary = tokens.color("accentInk"),
        onTertiary = tokens.color("accentContrast"),
        tertiaryContainer = tokens.color("accentSoft"),
        onTertiaryContainer = tokens.color("accentInk"),
        background = tokens.color("paper"),
        onBackground = tokens.color("ink"),
        surface = tokens.color("paper"),
        onSurface = tokens.color("ink"),
        surfaceVariant = tokens.color("paper2"),
        onSurfaceVariant = tokens.color("ink2"),
        surfaceTint = tokens.color("accent"),
        surfaceBright = tokens.color("surface"),
        surfaceDim = tokens.color("paper2"),
        surfaceContainerLowest = tokens.color("surface"),
        surfaceContainerLow = tokens.color("surface"),
        surfaceContainer = tokens.color("paper2"),
        surfaceContainerHigh = tokens.color("surface"),
        surfaceContainerHighest = tokens.color("paper2"),
        inverseSurface = tokens.color("ink"),
        inverseOnSurface = tokens.color("paper"),
        outline = tokens.color("ink3"),
        outlineVariant = tokens.color("rule"),
        error = tokens.color("danger"),
        onError = tokens.color("accentContrast"),
        errorContainer = tokens.color("dangerSoft"),
        onErrorContainer = tokens.color("ink"),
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
