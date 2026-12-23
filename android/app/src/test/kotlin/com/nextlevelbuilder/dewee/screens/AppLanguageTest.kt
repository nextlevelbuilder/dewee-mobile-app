package com.nextlevelbuilder.dewee.screens

import android.content.res.Configuration
import android.os.LocaleList
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab
import com.nextlevelbuilder.dewee.ui.relativeTime
import java.time.Duration
import java.time.Instant
import java.time.ZoneOffset
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test
import org.robolectric.annotation.Config
import org.xmlpull.v1.XmlPullParser

/** One language on the screen at a time: words, dates and times. */
class AppLanguageTest : ScreenTest() {
    private val now = Instant.parse("2026-03-10T08:00:00Z")

    @Test
    fun relativeTimesFollowTheGivenLanguage() {
        val vietnamese = Locale.forLanguageTag("vi")
        assertEquals("5 minutes ago", ago(Duration.ofMinutes(5), Locale.ENGLISH))
        assertEquals("5 phút trước", ago(Duration.ofMinutes(5), vietnamese))
        assertEquals("in 3 hours", ago(Duration.ofHours(-3), Locale.ENGLISH))
        assertEquals("sau 3 giờ nữa", ago(Duration.ofHours(-3), vietnamese))
        assertEquals("Feb 26, 2026", ago(Duration.ofDays(12), Locale.US))
        assertEquals("26 thg 2, 2026", ago(Duration.ofDays(12), vietnamese))
    }

    @Test
    @Config(qualifiers = "vi-rVN-w411dp-h891dp-port-notnight-420dpi")
    fun vietnameseScreensTellTheTimeInVietnamese() = with {
        launch()
        tapTab(ShellTab.TASKS)
        sees("2 phút trước")
        doesNotSee("ago")
    }

    @Test
    @Config(qualifiers = "fr-rFR-w411dp-h891dp-port-notnight-420dpi")
    fun languageWithoutATranslationReadsEnglishThroughout() = with {
        launch()
        tapTab(ShellTab.TASKS)
        sees("2 minutes ago")
        doesNotSee("il y a")
    }

    @Test
    fun systemOffersExactlyTheTranslatedLanguages() {
        val offered = robot.app.resources.getXml(R.xml.locales_config).use { config ->
            generateSequence { config.next().takeIf { it != XmlPullParser.END_DOCUMENT } }
                .filter { it == XmlPullParser.START_TAG && config.name == "locale" }
                .map { checkNotNull(config.getAttributeValue("http://schemas.android.com/apk/res/android", "name")) }
                .toList()
        }
        assertEquals(listOf("en", "vi"), offered)
        offered.forEach { tag ->
            val inThatLanguage = robot.app.createConfigurationContext(Configuration().apply { setLocales(LocaleList.forLanguageTags(tag)) })
            assertEquals(tag, inThatLanguage.getString(R.string.language_tag))
        }
    }

    private fun ago(distance: Duration, locale: Locale): String = relativeTime(now.minus(distance), now, locale, ZoneOffset.UTC)
}
