package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatAttachment
import com.nextlevelbuilder.dewee.core.ChatFileKind
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.network.ChatUpload
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** A file the person picked. Nothing is read from it until it is uploaded. */
interface PickedFile {
    /** The name as the picker gave it; it is made safe before it is shown or sent. */
    val name: String
    val mimeType: String?

    /** Null when the provider does not say. */
    val size: Long?

    /** Reads the bytes away from the main thread. Null: more than [limit] bytes. */
    @Throws(IOException::class)
    suspend fun read(limit: Long): ByteArray?
}

/** Reads at most [limit] bytes; null as soon as there are more, so a wrong size never fills memory. */
@Throws(IOException::class)
fun InputStream.readAtMost(limit: Long): ByteArray? {
    val out = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val count = read(buffer)
        if (count < 0) return out.toByteArray()
        if (out.size() + count > limit) return null
        out.write(buffer, 0, count)
    }
}

/** Why a picked file cannot go with the message. */
enum class AttachmentProblem(val canRetry: Boolean) {
    TOO_LARGE(false),
    EMPTY(false),
    UNREADABLE(true),
    TYPE_REFUSED(false),
    RATE_LIMITED(true),
    OFFLINE(true),
    NOT_ALLOWED(false),
    FAILED(true),
}

data class StagedFile(
    val id: Int,
    val name: String,
    val mimeType: String?,
    val size: Long?,
    val status: Status,
) {
    sealed interface Status {
        /** Not sent yet: the person has not agreed, or another file is uploading. */
        data object Waiting : Status

        data object Uploading : Status

        /** [mayBeUsed]: a turn of unknown outcome named it, and a reference is good for one turn. */
        data class Ready(val ref: ChatMediaRef, val mayBeUsed: Boolean = false) : Status

        data class Failed(val problem: AttachmentProblem, val requestId: String?) : Status
    }

    val ref: ChatMediaRef? get() = (status as? Status.Ready)?.ref

    /** How the message names the file until history does. */
    fun asAttachment() = ChatAttachment(
        mimeType = ref?.mimeType ?: mimeType ?: "application/octet-stream",
        kind = when (mimeType.orEmpty().substringBefore('/')) {
            "image" -> ChatFileKind.IMAGE
            "video" -> ChatFileKind.VIDEO
            "audio" -> ChatFileKind.AUDIO
            else -> ChatFileKind.DOCUMENT
        },
        filename = name,
        size = size,
    )
}

/**
 * The files waiting beside the composer. Each is uploaded first, one at a time, and the next message
 * names the references. A reference lives in memory only and is good for one turn.
 *
 * Uploading again after a lost answer is safe: an upload no message names does nothing.
 */
class ChatAttachments(
    private val scope: CoroutineScope,
    private val upload: suspend (ChatUpload) -> ChatMediaRef,
    private val onChange: () -> Unit,
) {
    private val oneAtATime = Mutex()
    private val picked = mutableMapOf<Int, PickedFile>()
    private val jobs = mutableMapOf<Int, Job>()
    private var nextId = 0

    var files: List<StagedFile> = emptyList()
        private set

    /** True after a pick held more files than one message takes; the rest were left out. */
    var leftOut: Boolean = false
        private set

    val allReady: Boolean get() = files.all { it.status is StagedFile.Status.Ready }

    /** Stages [added] in order, as many as one message takes. */
    fun add(added: List<PickedFile>) {
        val room = ChatFiles.MAX_UPLOADS_PER_MESSAGE - files.size
        leftOut = added.size > room
        files = files + added.take(room.coerceAtLeast(0)).map { file ->
            val size = file.size
            val status: StagedFile.Status = when {
                size == 0L -> failed(AttachmentProblem.EMPTY)
                size != null && size > ChatFiles.MAX_UPLOAD_BYTES -> failed(AttachmentProblem.TOO_LARGE)
                else -> StagedFile.Status.Waiting
            }
            nextId += 1
            if (status == StagedFile.Status.Waiting) picked[nextId] = file
            StagedFile(nextId, ChatFiles.safeFileName(file.name), file.mimeType, size, status)
        }
        onChange()
    }

    /** Uploads what is waiting. Called only once the person agreed that files leave the device. */
    fun start() {
        files.filter { it.status == StagedFile.Status.Waiting && jobs[it.id]?.isActive != true }.forEach { launchUpload(it.id) }
    }

    fun retry(id: Int) {
        val status = files.firstOrNull { it.id == id }?.status as? StagedFile.Status.Failed ?: return
        if (!status.problem.canRetry || id !in picked) return
        set(id, StagedFile.Status.Waiting)
        launchUpload(id)
    }

    /** Removes a file and stops its upload. */
    fun remove(id: Int) {
        jobs.remove(id)?.cancel()
        picked.remove(id)
        files = files.filterNot { it.id == id }
        leftOut = false
        onChange()
    }

    fun removeWaiting() {
        files.filter { it.status == StagedFile.Status.Waiting }.forEach { remove(it.id) }
    }

    /** Hands the ready files to a turn and empties the tray. */
    fun take(): List<StagedFile> {
        val taken = files
        files = emptyList()
        leftOut = false
        picked.clear()
        onChange()
        return taken
    }

    /** Puts a turn's files back beside the composer, where the person can still remove them. */
    fun putBack(returned: List<StagedFile>, mayBeUsed: Boolean) {
        val back = returned.mapNotNull { file ->
            val ready = file.status as? StagedFile.Status.Ready ?: return@mapNotNull null
            file.copy(status = ready.copy(mayBeUsed = mayBeUsed || ready.mayBeUsed))
        }
        val all = back + files
        leftOut = all.size > ChatFiles.MAX_UPLOADS_PER_MESSAGE
        all.drop(ChatFiles.MAX_UPLOADS_PER_MESSAGE).forEach { jobs.remove(it.id)?.cancel() }
        files = all.take(ChatFiles.MAX_UPLOADS_PER_MESSAGE)
        onChange()
    }

    fun clear() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
        picked.clear()
        files = emptyList()
        leftOut = false
        onChange()
    }

    private fun failed(problem: AttachmentProblem, requestId: String? = null) = StagedFile.Status.Failed(problem, requestId)

    private fun set(id: Int, status: StagedFile.Status, size: Long? = null) {
        files = files.map { if (it.id == id) it.copy(status = status, size = size ?: it.size) else it }
        onChange()
    }

    private fun launchUpload(id: Int) {
        jobs[id] = scope.launch {
            oneAtATime.withLock {
                val file = picked[id] ?: return@withLock
                val name = files.firstOrNull { it.id == id }?.name ?: return@withLock
                set(id, StagedFile.Status.Uploading)
                val status = try {
                    val bytes = file.read(ChatFiles.MAX_UPLOAD_BYTES)
                    when {
                        bytes == null -> failed(AttachmentProblem.TOO_LARGE)
                        bytes.isEmpty() -> failed(AttachmentProblem.EMPTY)
                        else -> StagedFile.Status.Ready(upload(ChatUpload(name, file.mimeType, bytes)))
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: RelayError) {
                    failed(problemOf(e), e.requestId)
                } catch (e: IOException) {
                    failed(AttachmentProblem.UNREADABLE)
                } catch (e: SecurityException) {
                    // The picker's permission to read the file ended.
                    failed(AttachmentProblem.UNREADABLE)
                }
                if (status is StagedFile.Status.Ready) picked.remove(id)
                set(id, status)
            }
        }
    }

    private fun problemOf(error: RelayError): AttachmentProblem = when (error) {
        is RelayError.Network -> AttachmentProblem.OFFLINE
        is RelayError.SignedOut -> AttachmentProblem.NOT_ALLOWED
        is RelayError.Malformed -> AttachmentProblem.FAILED
        is RelayError.Server -> when {
            error.status == 413 -> AttachmentProblem.TOO_LARGE
            error.status == 415 || error.code == "media_type_refused" -> AttachmentProblem.TYPE_REFUSED
            error.status == 429 -> AttachmentProblem.RATE_LIMITED
            error.status == 401 || error.status == 403 || error.status == 404 -> AttachmentProblem.NOT_ALLOWED
            else -> AttachmentProblem.FAILED
        }
    }
}
