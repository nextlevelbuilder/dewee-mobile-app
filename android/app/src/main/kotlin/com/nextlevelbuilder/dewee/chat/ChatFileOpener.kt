package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatFileRef
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.IOException
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Downloads one delivered file at a time for the chat on screen. A newer request replaces the last. */
class ChatFileOpener(
    private val workspaceId: String,
    private val tools: ChatTools,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    sealed interface State {
        data object Idle : State

        data class Loading(val ref: ChatFileRef) : State

        /** On this device; the screen hands it over once and then calls [close]. [toSave]: to a place the person picks. */
        data class Ready(val file: LocalChatFile, val toSave: Boolean) : State

        data class Failed(val ref: ChatFileRef, val toSave: Boolean, val problem: FileOpenProblem, val requestId: String?) : State
    }

    private val mutableState = MutableStateFlow<State>(State.Idle)
    val state: StateFlow<State> = mutableState.asStateFlow()
    private var job: Job? = null

    /** Nothing is asked for when the server does not deliver files, or this one is too large. */
    fun open(sessionKey: String, ref: ChatFileRef, toSave: Boolean = false) {
        job?.cancel()
        val refusal = when {
            !tools.supports().chatFiles -> FileOpenProblem.NOT_AVAILABLE
            !ref.isWithinDownloadLimit() -> FileOpenProblem.TOO_LARGE
            else -> null
        }
        if (refusal != null) {
            mutableState.value = State.Failed(ref, toSave, refusal, null)
            return
        }
        mutableState.value = State.Loading(ref)
        job = scope.launch {
            mutableState.value = try {
                val file = tools.fileCache.open(tools.files, workspaceId, sessionKey, ref)
                // Bytes that could act when opened are only ever saved, never handed to a viewer.
                State.Ready(file, toSave || !file.canView)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                State.Failed(ref, toSave, FileOpenProblem.of(e), (e as? RelayError)?.requestId)
            }
        }
    }

    /**
     * Copies [file] to where the person chose. It belongs to the workspace, not the screen, so
     * leaving the chat does not cut the copy short; [onDone] says whether all of it was written.
     */
    fun save(file: LocalChatFile, target: () -> OutputStream?, onDone: (Boolean) -> Unit) {
        scope.launch {
            val saved = withContext(io) {
                try {
                    val out = target() ?: return@withContext false
                    out.use { file.file.inputStream().use { source -> source.copyTo(it) } }
                    true
                } catch (e: IOException) {
                    false
                } catch (e: SecurityException) {
                    false
                }
            }
            onDone(saved)
        }
    }

    /** Stops a download, or forgets what the last one ended in. */
    fun close() {
        job?.cancel()
        job = null
        mutableState.value = State.Idle
    }
}
