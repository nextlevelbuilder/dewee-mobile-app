package com.nextlevelbuilder.dewee.ui.theme

/**
 * The subset of `shared/tokens/dewee-tokens.json` the app uses, as ARGB. A unit test compares
 * every entry with the shared file, so a token change that is not mirrored here fails the build.
 */
object DeweePalette {
    val light: Map<String, Long> = mapOf(
        "paper" to 0xFFFAFAFE,
        "paper2" to 0xFFF3F3FB,
        "surface" to 0xFFFEFEFF,
        "ink" to 0xFF141B3C,
        "ink2" to 0xFF3F455F,
        "ink3" to 0xFF66697C,
        "rule" to 0xFFD7D8E5,
        "accent" to 0xFF524CE3,
        "accentContrast" to 0xFFFCFBFF,
        "accentInk" to 0xFF4437CE,
        "accentSoft" to 0xFFE5E7FF,
        "danger" to 0xFFCC272E,
        "dangerSoft" to 0xFFFFE7E4,
        "seal" to 0xFFC22823,
    )

    val dark: Map<String, Long> = mapOf(
        "paper" to 0xFF121421,
        "paper2" to 0xFF181A2B,
        "surface" to 0xFF1A1C2E,
        "ink" to 0xFFEFEFF8,
        "ink2" to 0xFFC8C9D9,
        "ink3" to 0xFFA1A3B6,
        "rule" to 0xFF34364A,
        "accent" to 0xFF8985FF,
        "accentContrast" to 0xFF0A0C1A,
        "accentInk" to 0xFFB6B3FF,
        "accentSoft" to 0xFF292850,
        "danger" to 0xFFF97770,
        "dangerSoft" to 0xFF4D2623,
        "seal" to 0xFFF17260,
    )
}
