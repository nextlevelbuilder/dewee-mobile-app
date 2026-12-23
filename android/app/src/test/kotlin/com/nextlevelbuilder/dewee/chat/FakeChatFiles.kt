package com.nextlevelbuilder.dewee.chat

import com.nextlevelbuilder.dewee.core.Agent
import com.nextlevelbuilder.dewee.core.AgentList
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.core.ChatSessionStatus
import com.nextlevelbuilder.dewee.core.RelaySupports
import com.nextlevelbuilder.dewee.network.ChatFilesRelay
import com.nextlevelbuilder.dewee.network.ChatUpload
import com.nextlevelbuilder.dewee.network.OpenedChatFile
import com.nextlevelbuilder.dewee.network.RelayError
import java.io.File
import java.io.OutputStream
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers

/** Test relay for a chat's files and run status. Records what was asked. Test-only. */
class FakeChatFiles : ChatFilesRelay {
    val uploads = mutableListOf<ChatUpload>()
    val uploadFailures = ArrayDeque<Throwable>()

    /** While set, uploads wait for it. */
    var uploadGate: CompletableDeferred<Unit>? = null

    val opened = mutableListOf<Pair<String, String>>()
    var openFailure: Throwable? = null
    var openGate: CompletableDeferred<Unit>? = null
    var openedAs = OpenedChatFile("report.pdf", "application/pdf", 4)

    /** Answers in order; the last one repeats. */
    var statuses: MutableList<Result<ChatSessionStatus>> = mutableListOf(Result.success(ChatSessionStatus(false, null)))
    var statusReads = 0

    override suspend fun uploadChatFile(workspaceId: String, upload: ChatUpload): ChatMediaRef {
        uploads += upload
        uploadGate?.await()
        uploadFailures.removeFirstOrNull()?.let { throw it }
        return ChatMediaRef("uploads/${uploads.size}", upload.fileName, upload.mimeType)
    }

    override suspend fun openChatFile(
        workspaceId: String,
        sessionKey: String,
        path: String,
        into: OutputStream,
        maxBytes: Long,
    ): OpenedChatFile {
        opened += sessionKey to path
        into.write("data".toByteArray())
        openGate?.await()
        openFailure?.let { throw it }
        return openedAs
    }

    /** Runs while a status is being read. */
    var onStatus: () -> Unit = {}

    override suspend fun sessionStatus(workspaceId: String, sessionKey: String): ChatSessionStatus {
        statusReads += 1
        onStatus()
        return (if (statuses.size > 1) statuses.removeAt(0) else statuses.single()).getOrThrow()
    }

    override suspend fun agentSessions(workspaceId: String, agentKey: String, limit: Int, offset: Int): ChatSessionList =
        throw RelayError.Server(404, "not_found", "", null, null)
}

class MemoryConsent(var keys: Set<String> = emptySet()) : ConsentStorage {
    override fun read() = keys

    override fun write(keys: Set<String>) {
        this.keys = keys
    }
}

val SOME_AGENTS = AgentList(
    listOf(
        Agent("super-agent", "a1", "Super Agent", "active", "", "", isSuper = true),
        Agent("writer", "a2", "Writer", "active", "", "", isSuper = false),
        Agent("quiet", "a3", " ", "active", "", "", isSuper = false),
    ),
    "super-agent",
)

/** Chat tools of a workspace where the person agreed, unless [agreed] is false. Test-only. */
fun chatTools(
    workspaceId: String,
    files: FakeChatFiles = FakeChatFiles(),
    agreed: Boolean = true,
    supports: RelaySupports = RelaySupports(),
    directory: File = Files.createTempDirectory("chat-files").toFile(),
    io: CoroutineDispatcher = Dispatchers.Unconfined,
    readAgents: suspend () -> AgentList = { SOME_AGENTS },
): ChatTools {
    val consent = AiConsentStore("https://relay.example", MemoryConsent())
    if (agreed) consent.setAllowed(workspaceId, true)
    return ChatTools(files, consent, ChatFileCache(directory, io), { supports }, readAgents)
}

class FakePickedFile(
    override val name: String = "photo.png",
    override val mimeType: String? = "image/png",
    override val size: Long? = 3,
    private val bytes: () -> ByteArray? = { byteArrayOf(1, 2, 3) },
) : PickedFile {
    var reads = 0

    override suspend fun read(limit: Long): ByteArray? {
        reads += 1
        return bytes()
    }
}
