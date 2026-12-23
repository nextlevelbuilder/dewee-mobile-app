package com.nextlevelbuilder.dewee.screens

import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The real app in a phone-sized window, against [FakeServer]. */
@RunWith(RobolectricTestRunner::class)
@Config(application = ScreenTestApplication::class, sdk = [SCREEN_SDK], qualifiers = PHONE)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
abstract class ScreenTest {
    @get:Rule
    val rule = createEmptyComposeRule()

    protected lateinit var robot: ScreenRobot

    @Before
    fun prepare() {
        robot = ScreenRobot(rule)
    }

    @After
    fun closeApp() = robot.close()

    /** Brings a scene on, ready for its assertions. */
    protected fun show(scene: Scene) = with(robot) { scene.run(this) }

    protected fun with(block: ScreenRobot.() -> Unit) = robot.block()
}

const val SCREEN_SDK = 37
const val PHONE = "en-rUS-w411dp-h891dp-port-notnight-420dpi"
