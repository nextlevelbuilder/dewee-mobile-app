package com.nextlevelbuilder.dewee.ui

import android.text.format.DateUtils
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import java.time.Instant
import kotlinx.coroutines.delay

/** The current time, moving while the screen is shown, so an item closes on screen when its deadline passes. */
@Composable
fun rememberNow(): State<Instant> = produceState(Instant.now()) {
    while (true) {
        delay(TICK_MS)
        value = Instant.now()
    }
}

/** "in 5 minutes", "2 hours ago", in the device's language. */
fun relativeTime(at: Instant, now: Instant): String =
    DateUtils.getRelativeTimeSpanString(at.toEpochMilli(), now.toEpochMilli(), DateUtils.MINUTE_IN_MILLIS).toString()

private const val TICK_MS = 15_000L
