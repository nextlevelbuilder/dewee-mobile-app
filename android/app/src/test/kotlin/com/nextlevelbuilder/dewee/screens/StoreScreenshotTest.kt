package com.nextlevelbuilder.dewee.screens

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.ui.ShellTab
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Takes the Google Play screenshots from the running app: the real screens, with the made-up
 * workspace of the screen tests. Runs only with `-Pdewee.storeScreenshotDir=...`; see
 * docs/store/screenshots.md. The inbox and its requests are not here, because Android keeps them
 * out of every screenshot.
 */
@RunWith(ParameterizedRobolectricTestRunner::class)
@Config(application = ScreenTestApplication::class, sdk = [SCREEN_SDK])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StoreScreenshotTest(private val shot: Shot, private val device: Device, private val locale: Locale) {
    enum class Locale(val folder: String, val qualifier: String) {
        ENGLISH("en-US", "en-rUS"),
        VIETNAMESE("vi", "vi-rVN"),
    }

    enum class Device(val folder: String, val window: String, val density: String, val width: Int, val height: Int) {
        PHONE("phone", "w432dp-h768dp-port", "400dpi", 1080, 1920),
        TABLET_7("tablet-7", "w720dp-h1280dp-port", "xhdpi", 1440, 2560),
        TABLET_10("tablet-10", "w1280dp-h720dp-land", "xhdpi", 2560, 1440),
    }

    /** In the order of the listing. */
    enum class Shot(val file: String, val isDark: Boolean = false, val phoneOnly: Boolean = false, val show: ScreenRobot.(Device) -> Unit) {
        ANSWER("1-answer", show = {
            openConversation()
            sees(question(sample))
        }),
        TASKS("2-tasks", show = {
            // One window shows the list and a task side by side; the narrower ones show the list.
            if (it == Device.TABLET_10) {
                openTask()
                sees(R.string.task_open_run)
            } else {
                launch()
                tapTab(ShellTab.TASKS)
                sees(sample.runningTask)
            }
        }),
        STEPS("3-steps", show = {
            openTask()
            tap(R.string.task_open_run)
            sees(R.string.run_state_running)
        }),
        USAGE("4-usage", show = {
            openMore(R.string.more_usage)
            waitUntilGone(R.string.state_loading)
            // The names of the agents arrive after the numbers.
            sees(sample.bookkeeper)
        }),
        PERMISSION("5-permission", phoneOnly = true, show = {
            launch()
            writeFirstMessage()
            tap(R.string.chat_send)
            sees(R.string.chat_consent_title)
        }),
        REPLYING_DARK("6-replying-dark", isDark = true, show = { Scene.REPLYING.run(this) }),
    }

    @get:Rule
    val rule = createEmptyComposeRule()

    @Test
    fun isTaken() {
        val dir = System.getProperty("dewee.storeScreenshotDir")
        assumeTrue("Only taken on request", dir != null)
        val night = if (shot.isDark) "night" else "notnight"
        RuntimeEnvironment.setQualifiers("${locale.qualifier}-${device.window}-$night-${device.density}")
        val robot = ScreenRobot(rule)
        try {
            shot.show(robot, device)
            capture(File(dir, "${locale.folder}/${device.folder}/${shot.file}.png"))
        } finally {
            robot.close()
        }
    }

    @OptIn(ExperimentalRoborazziApi::class)
    private fun capture(file: File) {
        rule.waitForIdle()
        captureScreenRoboImage(file, RoborazziOptions(taskType = RoborazziTaskType.Record))
        val taken = BitmapFactory.decodeFile(file.path)
        assertEquals(device.width to device.height, taken.width to taken.height)
        // The stores refuse an alpha channel, also one that covers nothing.
        val opaque = Bitmap.createBitmap(taken.width, taken.height, Bitmap.Config.ARGB_8888)
        Canvas(opaque).apply { drawColor(Color.WHITE) }.drawBitmap(taken, 0f, 0f, null)
        opaque.setHasAlpha(false)
        file.outputStream().use { check(opaque.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    companion object {
        private fun question(sample: SampleWorkspace): String = sample.t("Summarise last week's sales from this file.", "Tóm tắt doanh thu tuần trước từ tệp này.")

        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0} {1} {2}")
        fun cases(): List<Array<Any>> = Shot.entries.flatMap { shot ->
            Device.entries.filter { it == Device.PHONE || !shot.phoneOnly }
                .flatMap { device -> Locale.entries.map { arrayOf(shot, device, it) } }
        }
    }
}
