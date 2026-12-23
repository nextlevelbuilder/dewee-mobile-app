package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatFileKind
import com.nextlevelbuilder.dewee.core.ChatFileRef
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.network.OpenedChatFile
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatFileOpenerTest {
    private val relay = FakeChatFiles()
    private val directory = Files.createTempDirectory("opener").toFile()

    private lateinit var tools: ChatTools

    private fun TestScope.opener(supported: Boolean = true): ChatFileOpener {
        val dispatcher = StandardTestDispatcher(testScheduler)
        tools = chatTools(WS, relay, supports = RelaySupports(chatFiles = supported), directory = directory, io = dispatcher)
        return ChatFileOpener(WS, tools, CoroutineScope(SupervisorJob() + dispatcher), dispatcher)
    }

    private fun ref(path: String = PATH, size: Long? = 4) = ChatFileRef(path, "report.pdf", "application/pdf", ChatFileKind.DOCUMENT, size)

    private fun kept() = directory.listFiles().orEmpty().toList()

    @Test
    fun deliveredFileIsFetchedThroughTheRelayIntoItsOwnFolder() = runTest {
        val opener = opener()
        opener.open("s1", ref())
        assertTrue(opener.state.value is ChatFileOpener.State.Loading)
        advanceUntilIdle()
        val ready = opener.state.value as ChatFileOpener.State.Ready
        assertEquals(listOf("s1" to requireNotNull(ref().openablePath)), relay.opened)
        assertEquals("data", ready.file.file.readText())
        assertEquals(listOf("report.pdf"), ready.file.file.parentFile!!.list()!!.toList())
        assertFalse(ready.toSave)
    }

    @Test
    fun typeThatCouldActIsOnlyEverSaved() = runTest {
        relay.openedAs = OpenedChatFile("page.html", "application/octet-stream", 4)
        val opener = opener()
        opener.open("s1", ref())
        advanceUntilIdle()
        assertTrue((opener.state.value as ChatFileOpener.State.Ready).toSave)
    }

    @Test
    fun pathThatIsNotADeliveredFileIsNeverAskedFor() = runTest {
        val opener = opener()
        for (path in listOf("https://evil.example/x", "../secret", "")) {
            opener.open("s1", ref(path))
            advanceUntilIdle()
            assertEquals(path, FileOpenProblem.GONE, (opener.state.value as ChatFileOpener.State.Failed).problem)
        }
        assertTrue(relay.opened.isEmpty())
    }

    @Test
    fun unsupportedAndTooLargeAreRefusedWithoutARequest() = runTest {
        opener(supported = false).let {
            it.open("s1", ref())
            assertEquals(FileOpenProblem.NOT_AVAILABLE, (it.state.value as ChatFileOpener.State.Failed).problem)
        }
        opener().let {
            it.open("s1", ref(size = ChatFiles.MAX_DOWNLOAD_BYTES + 1))
            assertEquals(FileOpenProblem.TOO_LARGE, (it.state.value as ChatFileOpener.State.Failed).problem)
        }
        advanceUntilIdle()
        assertTrue(relay.opened.isEmpty())
    }

    @Test
    fun failureKeepsTheRequestIdAndNoBytes() = runTest {
        val opener = opener()
        relay.openFailure = RelayError.Server(403, "file_forbidden", "", null, "req-403")
        opener.open("s1", ref(), toSave = true)
        advanceUntilIdle()
        assertEquals(ChatFileOpener.State.Failed(ref(), true, FileOpenProblem.DENIED, "req-403"), opener.state.value)
        assertTrue(kept().isEmpty())
    }

    @Test
    fun problemsAreToldApart() {
        fun server(status: Int, code: String = "x") = FileOpenProblem.of(RelayError.Server(status, code, "", null, null))
        assertEquals(FileOpenProblem.GONE, server(404, "file_not_found"))
        assertEquals(FileOpenProblem.NOT_AVAILABLE, server(404))
        assertEquals(FileOpenProblem.SIGN_IN, server(401))
        assertEquals(FileOpenProblem.RATE_LIMITED, server(429))
        assertEquals(FileOpenProblem.TOO_LARGE, server(413))
        assertEquals(FileOpenProblem.FAILED, server(500))
        assertEquals(FileOpenProblem.TOO_LARGE, FileOpenProblem.of(RelayError.Malformed(null, null, tooLarge = true)))
        assertEquals(FileOpenProblem.OFFLINE, FileOpenProblem.of(RelayError.Network(null, IOException("synthetic"))))
    }

    @Test
    fun closingWhileDownloadingKeepsNothing() = runTest {
        val opener = opener()
        relay.openGate = CompletableDeferred()
        opener.open("s1", ref())
        advanceUntilIdle()
        opener.close()
        relay.openGate!!.complete(Unit)
        advanceUntilIdle()
        assertEquals(ChatFileOpener.State.Idle, opener.state.value)
        assertTrue(kept().isEmpty())
    }

    @Test
    fun signOutWhileDownloadingKeepsNothing() = runTest {
        val opener = opener()
        relay.openGate = CompletableDeferred()
        opener.open("s1", ref())
        advanceUntilIdle()
        // The cache is emptied while the answer is still on its way.
        tools.fileCache.clear()
        relay.openGate!!.complete(Unit)
        advanceUntilIdle()
        assertTrue(opener.state.value is ChatFileOpener.State.Failed)
        assertTrue(kept().isEmpty())
    }

    @Test
    fun onlyTheNewestFilesAreKeptAndSignOutRemovesAll() = runTest {
        val opener = opener()
        repeat(ChatFileCache.KEPT_FILES + 2) {
            opener.open("s1", ref())
            advanceUntilIdle()
        }
        assertEquals(ChatFileCache.KEPT_FILES, kept().size)
        tools.fileCache.clear()
        assertTrue(kept().isEmpty())
    }

    @Test
    fun longNamesAreCutOnDiskAndKeepTheirEnding() = runTest {
        val name = "ệ".repeat(150) + ".pdf"
        relay.openedAs = OpenedChatFile(name, "application/pdf", 4)
        val opener = opener()
        opener.open("s1", ref())
        advanceUntilIdle()
        val file = (opener.state.value as ChatFileOpener.State.Ready).file
        assertTrue(file.file.name.toByteArray().size <= 200)
        assertTrue(file.file.name.endsWith(".pdf"))
        assertEquals(name, file.name)
    }

    @Test
    fun savingSaysWhetherAllOfItWasWritten() = runTest {
        val opener = opener()
        opener.open("s1", ref(), toSave = true)
        advanceUntilIdle()
        val file = (opener.state.value as ChatFileOpener.State.Ready).file
        val out = ByteArrayOutputStream()
        val answers = mutableListOf<Boolean>()
        opener.save(file, { out }, answers::add)
        opener.save(file, { null }, answers::add)
        opener.save(file, { throw IOException("synthetic") }, answers::add)
        advanceUntilIdle()
        assertEquals("data", out.toString())
        assertEquals(listOf(true, false, false), answers)
        tools.fileCache.clear()
        opener.save(file, { ByteArrayOutputStream() }, answers::add)
        advanceUntilIdle()
        assertFalse("the file was removed meanwhile", answers.last())
    }

    private companion object {
        const val WS = "ws_synthetic_0001"
        const val PATH = "/v1/files/workspace/report.pdf"
    }
}
