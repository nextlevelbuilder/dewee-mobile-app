package com.nextlevelbuilder.dewee.core

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HandoffLinksTest {
    private fun console(url: String) = HandoffLinks.isConsole(url, serverHost = "relay.example.com", consoleOrigin = "https://console.example.com")

    @Test
    fun aConsolePageIsOnTheServerOrTheConsoleTheServerNames() {
        assertTrue(console("https://relay.example.com/connectors/x"))
        assertTrue(console("https://console.example.com:443/connectors/x"))
        listOf(
            "http://console.example.com/x",
            "https://console.example.com:8443/x",
            "https://someone@console.example.com/x",
            "https://console.example.com.evil.example/x",
            "https://evil.example/https://console.example.com",
            "intent://console.example.com/x",
            "not a link",
        ).forEach { assertFalse(it, console(it)) }
        assertFalse(HandoffLinks.isConsole("https://console.example.com/x", "relay.example.com", consoleOrigin = null))
    }

    @Test
    fun onlyGoogleSignsInToGoogleAndOnlyThePickerPagePicks() {
        assertTrue(HandoffLinks.isGoogleSignIn("https://accounts.google.com/o/oauth2/v2/auth?state=a"))
        assertFalse(HandoffLinks.isGoogleSignIn("https://accounts.google.com.evil.example/o"))
        assertFalse(HandoffLinks.isGoogleSignIn("http://accounts.google.com/o"))
        assertTrue(HandoffLinks.isSheetPicker("https://gateway.example.com/v1/integrations/google/picker#t"))
        assertFalse(HandoffLinks.isSheetPicker("https://gateway.example.com/v1/integrations/google/picker?next=a"))
        assertFalse(HandoffLinks.isSheetPicker("https://gateway.example.com/other"))
    }
}
