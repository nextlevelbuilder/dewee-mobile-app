package com.nextlevelbuilder.dewee.ui

import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.RelativeDateTimeFormatter.Direction
import android.icu.text.RelativeDateTimeFormatter.RelativeUnit
import android.icu.util.ULocale
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import com.nextlevelbuilder.dewee.R
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.delay

/** The current time, moving while the screen is shown, so an item closes on screen when its deadline passes. */
@Composable
fun rememberNow(): State<Instant> = produceState(Instant.now()) {
    while (true) {
        delay(TICK_MS)
        value = Instant.now()
    }
}

/**
 * The locale dates, times and amounts are written in: the one whose words are on the screen. A
 * person whose device or app language has no translation reads English, so its dates are English too
 * and one sentence never mixes two languages.
 */
@Composable
@ReadOnlyComposable
fun appLocale(): Locale {
    val shown = stringResource(R.string.language_tag)
    return LocalConfiguration.current.locales[0].takeIf { it.language == shown } ?: Locale.forLanguageTag(shown)
}

/** "in 5 minutes", "2 hours ago", in the app's language. */
@Composable
@ReadOnlyComposable
fun relativeTime(at: Instant, now: Instant): String = when {
    // Said in words that also fit behind a verb: "Updated just now".
    Duration.between(now, at).abs() >= Duration.ofMinutes(1) -> relativeTime(at, now, appLocale())
    at.isAfter(now) -> stringResource(R.string.time_soon)
    else -> stringResource(R.string.time_just_now)
}

/** Counts whole minutes, hours or days; further away than a week it names the day. */
fun relativeTime(at: Instant, now: Instant, locale: Locale, zone: ZoneId = ZoneId.systemDefault()): String {
    val distance = Duration.between(now, at)
    val length = distance.abs()
    if (length >= WEEK) return DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale).withZone(zone).format(at)
    val format = RelativeDateTimeFormatter.getInstance(ULocale.forLocale(locale))
    val direction = if (distance.isNegative) Direction.LAST else Direction.NEXT
    return when {
        length.toMinutes() == 0L -> format.format(Direction.PLAIN, RelativeDateTimeFormatter.AbsoluteUnit.NOW)
        length.toHours() == 0L -> format.format(length.toMinutes().toDouble(), direction, RelativeUnit.MINUTES)
        length.toDays() == 0L -> format.format(length.toHours().toDouble(), direction, RelativeUnit.HOURS)
        else -> format.format(length.toDays().toDouble(), direction, RelativeUnit.DAYS)
    }
}

private val WEEK = Duration.ofDays(7)
private const val TICK_MS = 15_000L
