package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.ChatFileRef
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.network.ChatFilesRelay
import com.nextlevelbuilder.dewee.network.OpenedChatFile
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A delivered file on this device, ready to hand to another app. */
data class LocalChatFile(val file: File, val name: String, val contentType: String) {
    /** Only a type whose bytes stay inert may be opened directly; anything else can only be saved. */
    val canView: Boolean get() = contentType.substringBefore(';') != "application/octet-stream"
}

/**
 * Delivered files while another app shows them: in the app's private cache, one folder per file, so
 * the content provider can hand out one file and nothing beside it. Only the newest few are kept,
 * and [clear] removes all of them when the workspace closes, the sign-in ends or the app starts.
 */
class ChatFileCache(private val directory: File, private val io: CoroutineDispatcher = Dispatchers.IO) {
    private val lock = Any()

    /** Raised by [clear], so a download that ends after it keeps nothing. */
    private var generation = 0

    /** Downloads [ref] of chat [sessionKey]. The server checks the access again every time. */
    suspend fun open(relay: ChatFilesRelay, workspaceId: String, sessionKey: String, ref: ChatFileRef): LocalChatFile {
        val path = ref.openablePath ?: throw UnopenableFileException()
        val started = synchronized(lock) { generation }
        return withContext(io) {
            val folder = File(directory, UUID.randomUUID().toString())
            var kept = false
            try {
                if (!folder.mkdirs()) throw IOException("The file could not be stored.")
                val partial = File(folder, PARTIAL)
                val opened: OpenedChatFile = partial.outputStream().use { relay.openChatFile(workspaceId, sessionKey, path, it) }
                val target = File(folder, onDiskName(opened.fileName))
                synchronized(lock) {
                    if (generation != started) throw UnopenableFileException()
                    if (!partial.renameTo(target)) throw IOException("The file could not be stored.")
                    kept = true
                    removeOldest()
                }
                LocalChatFile(target, opened.fileName, opened.contentType)
            } finally {
                if (!kept) folder.deleteRecursively()
            }
        }
    }

    fun clear() {
        synchronized(lock) {
            generation += 1
            directory.deleteRecursively()
        }
    }

    private fun removeOldest() {
        directory.listFiles().orEmpty()
            .filter { folder -> folder.isDirectory && folder.list().orEmpty().none { it == PARTIAL } }
            .sortedByDescending { it.lastModified() }
            .drop(KEPT_FILES)
            .forEach { it.deleteRecursively() }
    }

    /** File systems count bytes, not characters: a long Vietnamese name is cut, its ending kept. */
    private fun onDiskName(name: String): String {
        if (name.toByteArray().size <= NAME_BYTES) return name.takeIf { it != PARTIAL } ?: "file"
        val ending = name.substringAfterLast('.', "").takeIf { it.length in 1..16 }?.let { ".$it" }.orEmpty()
        val stem = StringBuilder()
        var bytes = ending.toByteArray().size
        for (codePoint in name.removeSuffix(ending).codePoints()) {
            val text = String(Character.toChars(codePoint))
            bytes += text.toByteArray().size
            if (bytes > NAME_BYTES) break
            stem.append(text)
        }
        return stem.append(ending).toString()
    }

    companion object {
        const val KEPT_FILES = 5
        private const val PARTIAL = ".partial"
        private const val NAME_BYTES = 200
    }
}

/** Nothing safe to open: a path that is not a delivered file's, or a workspace that closed meanwhile. */
class UnopenableFileException : Exception()

/** Why a delivered file did not open, in the words the screen can explain. */
enum class FileOpenProblem {
    DENIED,
    GONE,
    TOO_LARGE,
    NOT_AVAILABLE,
    SIGN_IN,
    RATE_LIMITED,
    OFFLINE,
    FAILED,
    ;

    companion object {
        fun of(error: Throwable): FileOpenProblem = when (error) {
            is UnopenableFileException -> GONE
            is RelayError.SignedOut -> SIGN_IN
            is RelayError.Network -> OFFLINE
            is RelayError.Malformed -> if (error.tooLarge) TOO_LARGE else FAILED
            is RelayError.Server -> when {
                error.code == "file_forbidden" -> DENIED
                error.code == "file_not_found" -> GONE
                error.status == 413 -> TOO_LARGE
                error.status == 401 -> SIGN_IN
                error.status == 403 -> DENIED
                error.status == 404 -> NOT_AVAILABLE
                error.status == 429 -> RATE_LIMITED
                else -> FAILED
            }
            else -> FAILED
        }
    }
}

/** Whether a file of this size can be asked for at all. */
fun ChatFileRef.isWithinDownloadLimit(): Boolean = (size ?: 0) <= ChatFiles.MAX_DOWNLOAD_BYTES
