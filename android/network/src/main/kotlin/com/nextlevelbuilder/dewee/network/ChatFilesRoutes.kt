package com.nextlevelbuilder.dewee.network

import com.nextlevelbuilder.dewee.core.AgentKeys
import com.nextlevelbuilder.dewee.core.ChatFiles
import com.nextlevelbuilder.dewee.core.ChatMediaRef
import com.nextlevelbuilder.dewee.core.ChatSessionList
import com.nextlevelbuilder.dewee.core.ChatSessionStatus
import com.nextlevelbuilder.dewee.core.SessionKeys
import java.io.OutputStream
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody

/** One file to upload. The name is checked and the bytes are bounded; the server decides on the type. */
class ChatUpload(val fileName: String, val mimeType: String?, val bytes: ByteArray) {
    init {
        require(ChatFiles.isFileName(fileName)) { "file name is malformed" }
        require(ChatFiles.isUploadSize(bytes.size.toLong())) { "file size is out of range" }
    }
}

/** A delivered file that was saved: a safe name, and a type that stays inert when another app opens it. */
data class OpenedChatFile(val fileName: String, val contentType: String, val size: Long)

/** Files of a chat, and reads about one chat, beside [ChatRelay]. */
interface ChatFilesRelay {
    /** Uploads one file and answers the reference to send with the next message. */
    suspend fun uploadChatFile(workspaceId: String, upload: ChatUpload): ChatMediaRef

    /**
     * Writes a delivered file to [into]. [path] is the file's openable path and [sessionKey] the chat
     * it was delivered in. When this throws, drop whatever was written. An answer over [maxBytes]
     * is [RelayError.Malformed] with `tooLarge`.
     */
    suspend fun openChatFile(
        workspaceId: String,
        sessionKey: String,
        path: String,
        into: OutputStream,
        maxBytes: Long = ChatFiles.MAX_DOWNLOAD_BYTES,
    ): OpenedChatFile

    /** Whether a chat has a run going on. Served when `meta.supports.session_run_status` is true. */
    suspend fun sessionStatus(workspaceId: String, sessionKey: String): ChatSessionStatus

    /** The member's own chats with one agent, one page. */
    suspend fun agentSessions(workspaceId: String, agentKey: String, limit: Int = 20, offset: Int = 0): ChatSessionList
}

@Serializable
private data class ChatFileOpenBody(
    @SerialName("session_key") val sessionKey: String,
    val path: String,
)

internal class ChatFilesRoutes(private val calls: MemberCalls) : ChatFilesRelay {
    override suspend fun uploadChatFile(workspaceId: String, upload: ChatUpload): ChatMediaRef {
        val type = upload.mimeType?.toMediaTypeOrNull() ?: "application/octet-stream".toMediaType()
        val body = MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .addFormDataPart("file", upload.fileName, upload.bytes.toRequestBody(type))
            .build()
        return calls.post(calls.workspaceUrl(workspaceId, "chat", "media"), body, ChatMediaRef.serializer())
    }

    override suspend fun openChatFile(
        workspaceId: String,
        sessionKey: String,
        path: String,
        into: OutputStream,
        maxBytes: Long,
    ): OpenedChatFile {
        require(SessionKeys.isValid(sessionKey)) { "session_key is malformed" }
        require(ChatFiles.isFilePath(path)) { "path is malformed" }
        require(maxBytes in 1..ChatFiles.MAX_DOWNLOAD_BYTES) { "size bound is out of range" }
        return calls.download(
            calls.workspaceUrl(workspaceId, "chat", "files", "open"),
            jsonBody(ChatFileOpenBody.serializer(), ChatFileOpenBody(sessionKey, path)),
            into,
            maxBytes,
        ) { response, size ->
            OpenedChatFile(
                fileName = ChatFiles.nameFromDisposition(response.header("Content-Disposition"), ChatFiles.nameFromPath(path)),
                contentType = ChatFiles.safeContentType(response.header("Content-Type")),
                size = size,
            )
        }
    }

    override suspend fun sessionStatus(workspaceId: String, sessionKey: String): ChatSessionStatus {
        val url = calls.workspaceUrl(workspaceId, "sessions").newBuilder()
            .addEncodedPathSegment(SessionKeys.pathSegment(sessionKey))
            .addPathSegment("status")
            .build()
        return calls.get(url, ChatSessionStatus.serializer())
    }

    override suspend fun agentSessions(workspaceId: String, agentKey: String, limit: Int, offset: Int): ChatSessionList {
        require(AgentKeys.isValid(agentKey)) { "agent_key is malformed" }
        require(limit in 1..50 && offset >= 0) { "page is out of range" }
        val url = calls.workspaceUrl(workspaceId, "sessions")
            .with("agent_key" to agentKey, "limit" to limit, "offset" to offset)
        return calls.get(url, ChatSessionList.serializer())
    }
}
