package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatAttachmentsTest {
    private val relay = FakeChatFiles()

    private fun TestScope.tray() = ChatAttachments(this, { relay.uploadChatFile("ws", it) }, {})

    private fun ChatAttachments.problem(index: Int = 0) = (files[index].status as StagedFile.Status.Failed).problem

    @Test
    fun aMessageTakesTenFilesAndSaysWhatWasLeftOut() = runTest {
        val tray = tray()
        tray.add(List(8) { FakePickedFile("a$it.png") })
        assertFalse(tray.leftOut)
        tray.add(List(4) { FakePickedFile("b$it.png") })
        assertEquals(10, tray.files.size)
        assertTrue(tray.leftOut)
        tray.remove(tray.files.first().id)
        assertFalse(tray.leftOut)
    }

    @Test
    fun emptyAndTooLargeFilesAreNeverReadOrSent() = runTest {
        val tray = tray()
        val picked = listOf(FakePickedFile(size = 0), FakePickedFile(size = ChatFiles.MAX_UPLOAD_BYTES + 1))
        tray.add(picked)
        tray.start()
        advanceUntilIdle()
        assertEquals(listOf(AttachmentProblem.EMPTY, AttachmentProblem.TOO_LARGE), listOf(tray.problem(0), tray.problem(1)))
        assertEquals(listOf(0, 0), picked.map { it.reads })
        assertEquals(0, relay.uploads.size)
    }

    @Test
    fun aSizeTheProviderHidOrGotWrongIsFoundWhileReading() = runTest {
        val tray = tray()
        tray.add(listOf(FakePickedFile(size = null) { null }, FakePickedFile(size = 5) { ByteArray(0) }))
        tray.start()
        advanceUntilIdle()
        assertEquals(listOf(AttachmentProblem.TOO_LARGE, AttachmentProblem.EMPTY), listOf(tray.problem(0), tray.problem(1)))
        assertEquals(0, relay.uploads.size)
    }

    @Test
    fun readingStopsPastTheLimit() {
        assertArrayEquals(byteArrayOf(1, 2, 3), byteArrayOf(1, 2, 3).inputStream().readAtMost(3))
        assertNull(byteArrayOf(1, 2, 3, 4).inputStream().readAtMost(3))
    }

    @Test
    fun namesAreMadeSafeBeforeTheyLeave() = runTest {
        val tray = tray()
        tray.add(listOf(FakePickedFile("../../etc/pass\u202Egnp.exe")))
        tray.start()
        advanceUntilIdle()
        val sent = relay.uploads.single().fileName
        assertFalse(sent.contains('/') || sent.contains('\u202E'))
        assertEquals(sent, tray.files.single().name)
    }

    @Test
    fun filesUploadOneAtATimeAndARemovedOneStops() = runTest {
        val tray = tray()
        relay.uploadGate = CompletableDeferred()
        tray.add(listOf(FakePickedFile("a.png"), FakePickedFile("b.png")))
        tray.start()
        testScheduler.runCurrent()
        assertEquals(1, relay.uploads.size)
        assertEquals(listOf(StagedFile.Status.Uploading, StagedFile.Status.Waiting), tray.files.map { it.status })
        tray.remove(tray.files.first().id)
        relay.uploadGate!!.complete(Unit)
        advanceUntilIdle()
        assertEquals(listOf("b.png"), tray.files.map { it.name })
        assertTrue(tray.allReady)
    }

    @Test
    fun refusalsAreToldApartAndOnlySomeCanBeRetried() = runTest {
        fun server(status: Int, code: String = "x") = RelayError.Server(status, code, "", null, "req-$status")
        val cases = listOf(
            server(413) to AttachmentProblem.TOO_LARGE,
            server(415) to AttachmentProblem.TYPE_REFUSED,
            server(400, "media_type_refused") to AttachmentProblem.TYPE_REFUSED,
            server(429) to AttachmentProblem.RATE_LIMITED,
            server(403) to AttachmentProblem.NOT_ALLOWED,
            server(500) to AttachmentProblem.FAILED,
            RelayError.Network("req-net", IOException("synthetic")) to AttachmentProblem.OFFLINE,
            RelayError.SignedOut() to AttachmentProblem.NOT_ALLOWED,
        )
        for ((error, problem) in cases) {
            val tray = tray()
            relay.uploadFailures.addLast(error)
            tray.add(listOf(FakePickedFile()))
            tray.start()
            advanceUntilIdle()
            assertEquals(StagedFile.Status.Failed(problem, error.requestId), tray.files.single().status)
            tray.retry(tray.files.single().id)
            advanceUntilIdle()
            assertEquals("$problem", problem.canRetry, tray.allReady)
        }
    }

    @Test
    fun aFileThatCannotBeReadAnyMoreSaysSo() = runTest {
        for (error in listOf(IOException("synthetic"), SecurityException("synthetic"))) {
            val tray = tray()
            tray.add(listOf(FakePickedFile { throw error }))
            tray.start()
            advanceUntilIdle()
            assertEquals(AttachmentProblem.UNREADABLE, tray.problem())
        }
    }

    @Test
    fun returnedFilesComeFirstAndNeverExceedTheLimit() = runTest {
        val tray = tray()
        tray.add(List(6) { FakePickedFile("old$it.png") })
        tray.start()
        advanceUntilIdle()
        val turn = tray.take()
        assertTrue(tray.files.isEmpty())
        tray.add(List(6) { FakePickedFile("new$it.png") })
        tray.start()
        tray.putBack(turn, mayBeUsed = true)
        advanceUntilIdle()
        assertEquals(10, tray.files.size)
        assertTrue(tray.leftOut)
        assertEquals("old0.png", tray.files.first().name)
        assertTrue((tray.files.first().status as StagedFile.Status.Ready).mayBeUsed)
        assertFalse((tray.files.last().status as StagedFile.Status.Ready).mayBeUsed)
    }
}
