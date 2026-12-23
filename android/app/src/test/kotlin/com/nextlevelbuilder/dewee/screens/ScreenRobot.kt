package com.nextlevelbuilder.dewee.screens

import android.app.Activity
import android.app.Application
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Looper
import androidx.annotation.PluralsRes
import androidx.annotation.StringRes
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ComposeTimeoutException
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.nextlevelbuilder.dewee.AppGraph
import com.nextlevelbuilder.dewee.DeweeApplication
import com.nextlevelbuilder.dewee.MainActivity
import com.nextlevelbuilder.dewee.R
import com.nextlevelbuilder.dewee.auth.StoredTokens
import com.nextlevelbuilder.dewee.auth.TokenStore
import com.nextlevelbuilder.dewee.navigation.AppRoute
import com.nextlevelbuilder.dewee.ui.ShellTab
import com.nextlevelbuilder.dewee.workspace.WorkspaceStore
import java.time.Duration
import org.robolectric.Shadows.shadowOf

/** The app with its own wiring; only the server and the token storage are the test's. */
class ScreenTestApplication : DeweeApplication() {
    val server = FakeServer()
    val tokens = MemoryTokens()

    override val graph: AppGraph by lazy { AppGraph(this, server.transport(), tokens) }
}

class MemoryTokens : TokenStore {
    private var stored: StoredTokens? = null

    override fun load(): StoredTokens? = stored

    override fun save(tokens: StoredTokens) {
        stored = tokens
    }

    override fun clear() {
        stored = null
    }
}

/** Uses the running app the way a person does: finds what is written on the screen and taps it. */
class ScreenRobot(private val rule: ComposeTestRule) {
    val app: ScreenTestApplication = ApplicationProvider.getApplicationContext()
    val server: FakeServer = app.server
    val sample = SampleWorkspace(vietnamese = app.getString(R.string.language_tag) == "vi").also { it.serve(server) }
    val graph: AppGraph get() = app.graph
    private var window: ActivityScenario<MainActivity>? = null

    fun t(en: String, vi: String): String = sample.t(en, vi)

    fun string(@StringRes id: Int, vararg args: Any): String = app.getString(id, *args)

    fun plural(@PluralsRes id: Int, count: Int): String = app.resources.getQuantityString(id, count, count)

    /** Starts the app; signed in, it waits until the workspace is open. */
    fun launch(signedIn: Boolean = true) {
        if (signedIn) app.tokens.save(StoredTokens("sample-access", "sample-refresh", Long.MAX_VALUE, "workspaces chat"))
        window = ActivityScenario.launch(MainActivity::class.java)
        if (signedIn) waitFor("the workspace") { graph.workspaces.state.value.access !is WorkspaceStore.Access.Loading && graph.workspaces.state.value.access !is WorkspaceStore.Access.NotLoaded }
    }

    fun close() {
        server.close()
        window?.close()
    }

    /** What a redirect from the browser does: the running window gets the link. */
    fun openLink(link: String) = onActivity {
        InstrumentationRegistry.getInstrumentation().callActivityOnNewIntent(it, Intent(Intent.ACTION_VIEW, Uri.parse(link), it, MainActivity::class.java))
    }

    fun onActivity(block: (Activity) -> Unit) {
        checkNotNull(window).onActivity(block)
        rule.waitForIdle()
    }

    fun nextStartedIntent(): Intent? = shadowOf(app as Application).nextStartedActivity

    /** Starts a sign-in and returns the page the browser was sent to. */
    fun startInBrowser(): Uri {
        generateSequence { nextStartedIntent() }.forEach { _ -> }
        tap(R.string.signin_button)
        var opened: Uri? = null
        waitFor("the browser") {
            opened = nextStartedIntent()?.data ?: opened
            opened != null
        }
        return checkNotNull(opened)
    }

    fun open(route: AppRoute) = onActivity { check(graph.navigator.open(route)) }

    fun tapTab(tab: ShellTab) {
        val matcher = hasText(string(tab.label)) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
        waitFor("the tab ${tab.name}") { isThere(matcher) }
        rule.onNode(matcher).performClick()
        rule.waitForIdle()
    }

    /** Picks files in the system's picker, which answers with addresses of another app. */
    fun attachFiles(vararg names: String) {
        tap(R.string.chat_attach)
        tap(R.string.chat_attach_files)
        val uris = names.map { Uri.Builder().scheme("content").authority("com.example.files").appendPath(it).build() }
        uris.forEach { uri -> shadowOf(app.contentResolver).registerInputStreamSupplier(uri) { "sample".byteInputStream() } }
        onActivity { activity ->
            val picker = shadowOf(activity).nextStartedActivityForResult.intent
            val picked = ClipData.newRawUri("", uris.first()).apply { uris.drop(1).forEach { addItem(ClipData.Item(it)) } }
            shadowOf(activity).receiveResult(picker, Activity.RESULT_OK, Intent().apply { clipData = picked })
        }
    }

    /** Leaves the app and comes back, which reads everything again. */
    fun reopenApp() {
        checkNotNull(window).moveToState(Lifecycle.State.CREATED).moveToState(Lifecycle.State.RESUMED)
        rule.waitForIdle()
    }

    fun waitFor(what: String, condition: () -> Boolean) {
        try {
            rule.waitUntil(what, TIMEOUT_MS) {
                // Answers arrive on other threads and are handed to the main one, which only runs when it is told to.
                shadowOf(Looper.getMainLooper()).idle()
                condition()
            }
        } catch (e: ComposeTimeoutException) {
            throw AssertionError("$what was not reached.\nThe app shows: ${shown()}\nIt asked for: ${server.sent.map { "${it.method} ${it.path}" }}", e)
        }
        rule.waitForIdle()
    }

    private fun shown(): List<String> = rule.onAllNodes(hasText("", substring = true))
        .fetchSemanticsNodes(atLeastOneRootRequired = false)
        .flatMap { node -> node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } }

    private fun isThere(matcher: SemanticsMatcher): Boolean =
        rule.onAllNodes(matcher).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    /** An answer of an agent is one passage to a screen reader, and so it is found by what is spoken. */
    private fun says(text: String): SemanticsMatcher = hasText(text, substring = true) or hasContentDescription(text, substring = true)

    fun sees(@StringRes id: Int, vararg args: Any): SemanticsNodeInteraction = sees(string(id, *args))

    /** Waits for [text] and brings it into view; fails when a person could not get to it. */
    fun sees(text: String): SemanticsNodeInteraction {
        waitFor("\"$text\"") { isThere(says(text)) || scrollsListTo(says(text)) }
        val node = rule.onAllNodes(says(text)).onFirst()
        bringIntoView(node)
        node.assertIsDisplayed()
        return node
    }

    /** Waits for [text] without scrolling to it, for tests of where a list stands. */
    fun waitUntilThere(text: String) = waitFor("\"$text\"") { isThere(says(text)) }

    fun doesNotSee(@StringRes id: Int, vararg args: Any) = doesNotSee(string(id, *args))

    fun doesNotSee(text: String) {
        rule.waitForIdle()
        check(!isThere(says(text))) { "\"$text\" is on the screen" }
    }

    fun waitUntilGone(@StringRes id: Int, vararg args: Any) {
        val text = string(id, *args)
        waitFor("a screen without \"$text\"") { !isThere(says(text)) }
    }

    fun button(text: String): SemanticsNodeInteraction {
        val matcher = (hasText(text) or hasContentDescription(text)) and hasClickAction() and !hasSetTextAction()
        waitFor("the button \"$text\"") { isThere(matcher) || scrollsListTo(matcher) }
        val inDialog = matcher and hasAnyAncestor(isDialog())
        val node = rule.onAllNodes(if (isThere(inDialog)) inDialog else matcher).onFirst()
        bringIntoView(node)
        return node
    }

    fun button(@StringRes id: Int, vararg args: Any): SemanticsNodeInteraction = button(string(id, *args))

    fun hasButton(@StringRes id: Int): Boolean {
        rule.waitForIdle()
        return isThere((hasText(string(id)) or hasContentDescription(string(id))) and hasClickAction())
    }

    fun tap(text: String) {
        button(text).assertIsDisplayed().performClick()
        rule.waitForIdle()
    }

    fun tap(@StringRes id: Int, vararg args: Any) = tap(string(id, *args))

    /** Taps a whole row, whose text holds more than [text]. */
    fun tapRow(text: String) = tapRow(text, says(text))

    /** Taps the row whose title is exactly [title], also when another row mentions the same word. */
    fun tapRowTitled(title: String) = tapRow(title, hasText(title))

    private fun tapRow(text: String, words: SemanticsMatcher) {
        val matcher = words and hasClickAction()
        waitFor("the row \"$text\"") { isThere(matcher) || scrollsListTo(matcher) }
        val node = rule.onAllNodes(matcher).onFirst()
        bringIntoView(node)
        node.assertIsDisplayed().performClick()
        rule.waitForIdle()
    }

    /** Opens a link inside an answer the way a screen reader offers it: as an action of the message. */
    fun tapLink(words: String) {
        sees(words)
        val actions = rule.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).fetchSemanticsNodes()
            .flatMap { it.config[SemanticsActions.CustomActions] }
        onActivity { check(actions.first { words in it.label }.action()) }
    }

    fun type(@StringRes label: Int, text: String) {
        val field = hasSetTextAction() and hasText(string(label))
        waitFor("the field \"${string(label)}\"") { isThere(field) }
        val node = rule.onNode(field)
        bringIntoView(node)
        node.assertIsDisplayed().performTextReplacement(text)
        rule.waitForIdle()
    }

    /** Swipes the messages down, towards older ones, and lets go; [onFrame] runs while the list still glides. */
    fun flingToOlderMessages(onFrame: (Int) -> Unit) {
        rule.mainClock.autoAdvance = false
        rule.onAllNodes(hasScrollToNodeAction()).onFirst().performTouchInput { swipeDown(startY = height * 0.3f, endY = height * 0.7f, durationMillis = 80) }
        repeat(FLING_FRAMES) { frame ->
            onFrame(frame)
            // The stream is read on another thread, and the main one only runs when it is told to.
            Thread.sleep(10)
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
            rule.mainClock.advanceTimeByFrame()
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
    }

    /** Drags the messages by [steps] in pixels, down is positive, and lifts the finger only after it rests. */
    fun dragMessages(vararg steps: Float) {
        rule.onAllNodes(hasScrollToNodeAction()).onFirst().performTouchInput {
            down(center)
            steps.forEach { step -> repeat(20) { moveBy(Offset(0f, step / 20)) } }
            repeat(10) { moveBy(Offset.Zero, delayMillis = 50) }
            up()
        }
        rule.waitForIdle()
    }

    /** Presses the action key of the keyboard. */
    fun submit(@StringRes label: Int) {
        rule.onNode(hasSetTextAction() and hasText(string(label))).performImeAction()
        rule.waitForIdle()
    }

    private fun bringIntoView(node: SemanticsNodeInteraction) {
        var parent = node.fetchSemanticsNode().parent
        while (parent != null && SemanticsActions.ScrollBy !in parent.config) parent = parent.parent
        if (parent != null) node.performScrollTo()
        rule.waitForIdle()
    }

    /** A long list only composes what is near the screen, so what is further down is scrolled to. */
    private fun scrollsListTo(matcher: SemanticsMatcher): Boolean {
        val lists = rule.onAllNodes(hasScrollToNodeAction())
        val count = lists.fetchSemanticsNodes(atLeastOneRootRequired = false).size
        return (0 until count).any { runCatching { lists[it].performScrollToNode(matcher) }.isSuccess }
    }

    private companion object {
        const val TIMEOUT_MS = 10_000L
        const val FLING_FRAMES = 180
    }
}
