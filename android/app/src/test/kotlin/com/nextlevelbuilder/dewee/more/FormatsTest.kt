package com.nextlevelbuilder.dewee.more

import java.time.Instant
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FormatsTest {
    @Test
    fun aSmallCostIsNotRoundedToNothing() {
        assertEquals("$0.0042", formatMoney(0.0042, "USD", Locale.US))
        assertEquals("$12.35", formatMoney(12.345678, "USD", Locale.US))
        assertEquals("$0.00", formatMoney(0.0, "USD", Locale.US))
    }

    @Test
    fun capsAreCountedInMillionths() {
        assertEquals("$0.25", formatMicros(250_000, Locale.US))
        assertEquals("$1,000.00", formatMicros(1_000_000_000, Locale.US))
    }

    @Test
    fun aCurrencyThisDeviceDoesNotKnowIsNamedAndNeverShownAsAnother() {
        assertEquals("1.50 credits", formatMoney(1.5, "credits", Locale.US))
        assertEquals("$0.00", formatMoney(Double.NaN, "USD", Locale.US))
    }

    @Test
    fun serverWindowsAreWrittenInUtc() {
        val text = formatUtc(Instant.parse("2026-12-19T23:30:00Z"), Locale.US)
        assertTrue(text, text.contains("Dec 19, 2026") && text.contains("11:30"))
    }

    @Test
    fun copiedDiagnosticsNameNoPersonAndNoSecret() {
        val text = Diagnostics("1.0.0", 1000001, "16", 36, "relay.synthetic.example", null, isSignedIn = true).text()
        assertEquals(
            "Dewee for Android 1.0.0 (1000001)\nAndroid 16 (API 36)\nServer: relay.synthetic.example\nContract: not reached\nSigned in: yes",
            text,
        )
        assertFalse(text.contains("@"))
    }
}
