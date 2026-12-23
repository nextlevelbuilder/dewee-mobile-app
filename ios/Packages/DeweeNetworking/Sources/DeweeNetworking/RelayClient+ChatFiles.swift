import DeweeCore
import Foundation

/// Files in a chat, and whether a run is live in it.
extension RelayClient {
    /// `POST /workspaces/{id}/chat/media`: uploads one file; send the answer back in
    /// `ChatTurnRequest.media`. Serve this only while `meta.supports` lists chat attachments.
    public func uploadChatMedia(
        workspaceID: String, data: Data, fileName: String, contentType: String, tokens: AccessTokenProviding
    ) async throws -> ChatMediaUpload {
        guard !data.isEmpty, data.count <= ChatFileSafety.maxUploadBytes else { throw RelayError.invalidInput("file size") }
        let form = MultipartFile(data: data, fileName: ChatFileSafety.fileName(fileName), contentType: contentType)
        return try await send(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "chat", "media"],
            body: form.body, contentType: form.contentTypeHeader, timeout: Self.fileTimeout
        ), tokens: tokens)
    }

    /// `POST /workspaces/{id}/chat/files/open`: the bytes of one file the agent delivered.
    /// The name and type are cleaned here; treat the bytes as untrusted.
    public func openChatFile(
        workspaceID: String, sessionKey: String, file: ChatFileRef, tokens: AccessTokenProviding
    ) async throws -> ChatFileContent {
        _ = try RelayInput.sessionKeySegment(sessionKey)
        guard ChatFileSafety.isAgentFilePath(file.path) else { throw RelayError.invalidInput("file path") }
        let answer = try await perform(RelayCall(
            method: "POST", path: ["workspaces", workspaceID, "chat", "files", "open"],
            body: try JSONEncoder().encode(ChatFileOpenRequest(sessionKey: sessionKey, path: file.path)),
            accept: "*/*", maxResponseBytes: ChatFileSafety.maxFileBytes, timeout: Self.fileTimeout
        ), tokens: tokens)
        let served = ChatFileSafety.dispositionFileName(answer.response.value(forHTTPHeaderField: "Content-Disposition"))
        return ChatFileContent(
            data: answer.data,
            fileName: ChatFileSafety.fileName(served ?? file.fileName),
            contentType: ChatFileSafety.contentType(answer.response.value(forHTTPHeaderField: "Content-Type"))
        )
    }

    /// `GET /workspaces/{id}/sessions/{key}/status`. Serve this only while `meta.supports` lists it.
    public func sessionStatus(
        workspaceID: String, sessionKey: String, tokens: AccessTokenProviding
    ) async throws -> ChatSessionStatus {
        return try await send(RelayCall(
            method: "GET",
            path: [
                "workspaces", try RelayConfiguration.encodedSegment(workspaceID), "sessions",
                try RelayInput.sessionKeySegment(sessionKey), "status",
            ],
            isPathEncoded: true
        ), tokens: tokens)
    }

    private static let fileTimeout: TimeInterval = 120
}

/// A `multipart/form-data` body with the single `file` part the upload route takes.
struct MultipartFile {
    let boundary: String
    let body: Data

    init(data: Data, fileName: String, contentType: String, boundary: String = "dewee-\(UUID().uuidString)") {
        self.boundary = boundary
        // Browsers escape a quote in a part's name the same way; the name holds no controls by now.
        let name = fileName.replacingOccurrences(of: "\"", with: "%22")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\n".utf8))
        body.append(Data("Content-Type: \(Self.mediaType(contentType))\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        self.body = body
    }

    var contentTypeHeader: String { "multipart/form-data; boundary=\(boundary)" }

    /// `type/subtype` in header-safe characters, or the type that claims nothing.
    private static func mediaType(_ raw: String) -> String {
        let isType = raw.utf8.count <= 127
            && raw.range(of: #"\A[A-Za-z0-9!#$&^_.+-]+/[A-Za-z0-9!#$&^_.+-]+\z"#, options: .regularExpression) != nil
        return isType ? raw.lowercased() : "application/octet-stream"
    }
}
