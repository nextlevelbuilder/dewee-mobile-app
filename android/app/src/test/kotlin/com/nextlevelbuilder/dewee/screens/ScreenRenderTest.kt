package com.nextlevelbuilder.dewee.screens

import android.content.res.Configuration
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isPopup
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.nextlevelbuilder.dewee.R
import java.io.File
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Draws every [Scene] as a phone, a phone in the dark, a phone with the largest text and a tablet
 * show it, page by page, and fails on what a person could not read or hit. With
 * `-Pdewee.screenshotDir=...` it also writes the pages as images, to be looked at.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@Config(application = ScreenTestApplication::class, sdk = [SCREEN_SDK])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenRenderTest(private val scene: Scene, private val look: Look) {
    enum class Look(val qualifiers: String, val fontScale: Float = 1f) {
        PHONE_LIGHT_EN(PHONE),
        PHONE_DARK_VI("vi-rVN-w411dp-h891dp-port-night-420dpi"),
        PHONE_LARGE_TEXT_VI("vi-rVN-w411dp-h891dp-port-notnight-420dpi", fontScale = 2f),
        TABLET_EN("en-rUS-w1280dp-h800dp-land-notnight-xhdpi"),
    }

    @get:Rule
    val rule = createEmptyComposeRule()

    private val faults = sortedSetOf<String>()

    @Test
    fun canBeReadAndUsed() {
        RuntimeEnvironment.setQualifiers(look.qualifiers)
        RuntimeEnvironment.setFontScale(look.fontScale)
        val robot = ScreenRobot(rule)
        try {
            scene.run(robot)
            var page = 1
            inspect(page)
            if (scroll(toStart = true)) inspect(++page)
            while (page < MAX_PAGES && scroll(toStart = false)) inspect(++page)
        } finally {
            robot.close()
        }
        assertEquals("", faults.joinToString("\n"))
    }

    private fun inspect(page: Int) {
        rule.waitForIdle()
        capture(page)
        rule.onAllNodes(hasText("", substring = true), useUnmergedTree = true)
            .fetchSemanticsNodes(atLeastOneRootRequired = false)
            .forEach { node ->
                cutOff(node)?.let { faults += "Cut off: $it" }
                if (look.qualifiers.startsWith("vi")) (wordsOf(node).firstOrNull { it in englishOnly })?.let { faults += "Not translated: $it" }
            }
        rule.onAllNodes(hasClickAction()).fetchSemanticsNodes(atLeastOneRootRequired = false).forEach { node ->
            val name = nameOf(node)
            if (name.isBlank()) faults += "No name: a button at ${node.boundsInRoot}"
            val density = node.layoutInfo.density.density
            val touch = node.touchBoundsInRoot
            // What scrolls out of the page is judged on the page that shows it whole.
            val isWhole = node.boundsInRoot.height >= node.size.height && node.boundsInRoot.width >= node.size.width
            if (isWhole && (touch.height / density < MIN_TOUCH_DP || touch.width / density < MIN_TOUCH_DP)) {
                faults += "Too small to hit: $name (${(touch.width / density).toInt()} x ${(touch.height / density).toInt()} dp)"
            }
        }
    }

    /** The app's English sentences that read differently in Vietnamese. */
    private val englishOnly: Set<String> by lazy {
        val app = RuntimeEnvironment.getApplication()
        val english = app.createConfigurationContext(Configuration(app.resources.configuration).apply { setLocale(Locale.ENGLISH) })
        R.string::class.java.fields.map { it.getInt(null) }
            .mapNotNullTo(HashSet()) { id -> english.getString(id).takeIf { it != app.getString(id) } }
    }

    private fun wordsOf(node: SemanticsNode): List<String> =
        node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }

    private fun cutOff(node: SemanticsNode): String? {
        val layouts = mutableListOf<TextLayoutResult>()
        node.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.let { read -> check(read(layouts)) }
        return layouts.firstOrNull(::losesWords)?.layoutInput?.text?.text
    }

    /** `hasVisualOverflow` also counts text that fits, so the lines are measured instead. */
    private fun losesWords(layout: TextLayoutResult): Boolean =
        layout.multiParagraph.didExceedMaxLines ||
            layout.multiParagraph.height > layout.size.height + 1 ||
            (0 until layout.lineCount).any { layout.isLineEllipsized(it) || layout.getLineRight(it) - layout.getLineLeft(it) > layout.size.width + 1 }

    private fun nameOf(node: SemanticsNode): String = wordsOf(node).joinToString(" ")

    /** Moves what fills the window, or the dialog over it, by most of a page; false when it is at the end. */
    private fun scroll(toStart: Boolean): Boolean {
        val scrolls = SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)
        val onTop = scrolls and (hasAnyAncestor(isDialog()) or hasAnyAncestor(isPopup()))
        val matcher = if (rule.onAllNodes(isDialog() or isPopup()).fetchSemanticsNodes(atLeastOneRootRequired = false).isEmpty()) scrolls else onTop
        val nodes = rule.onAllNodes(matcher).fetchSemanticsNodes(atLeastOneRootRequired = false)
        val index = nodes.indices.maxByOrNull { nodes[it].size.width.toLong() * nodes[it].size.height } ?: return false
        val range = nodes[index].config[SemanticsProperties.VerticalScrollAxisRange]
        val before = range.value()
        if (toStart && before == 0f || !toStart && before >= range.maxValue()) return false
        val step = nodes[index].size.height * 0.85f
        rule.onAllNodes(matcher)[index].performSemanticsAction(SemanticsActions.ScrollBy) { scrollBy -> check(scrollBy(0f, if (toStart) -1_000_000f else step)) }
        rule.waitForIdle()
        return range.value() != before
    }

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(page: Int) {
        val dir = System.getProperty("dewee.screenshotDir") ?: return
        val name = "${scene.name}-${look.name}".lowercase() + if (page == 1) "" else "-$page"
        captureScreenRoboImage(File(dir, "$name.png"), RoborazziOptions(taskType = RoborazziTaskType.Record))
    }

    companion object {
        private const val MIN_TOUCH_DP = 47.5f
        private const val MAX_PAGES = 8

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0} {1}")
        fun cases(): List<Array<Any>> = Scene.entries.flatMap { scene -> Look.entries.map { arrayOf(scene, it) } }
    }
}
