import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation

/// A photo or file the person chose for their next message. Held in memory only: it is uploaded
/// when the message is sent, never before, and is gone when the workspace closes.
public struct ChatDraftAttachment: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let fileName: String
    public let mimeType: String
    public let data: Data

    public init(id: UUID = UUID(), fileName: String, mimeType: String, data: Data) {
        self.id = id
        self.fileName = ChatFileSafety.fileName(fileName)
        self.mimeType = mimeType
        self.data = data
    }

    public var kind: ChatFileKind {
        switch mimeType.split(separator: "/").first?.lowercased() {
        case "image": return .image
        case "video": return .video
        case "audio": return .audio
        default: return .document
        }
    }

    var sent: ChatAttachment {
        ChatAttachment(fileName: fileName, mimeType: mimeType, kind: kind, size: data.count)
    }
}

/// Why a file was not attached or not uploaded.
public struct ChatAttachmentProblem: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable, CaseIterable {
        case tooMany, tooLarge, empty
        /// The device could not read the chosen file.
        case unreadable
        /// This server does not take files in chats.
        case unsupported
        case typeRefused, refused, rateLimited, offline
        case signedOut
        case failed
    }

    public let kind: Kind
    /// Nil when the problem is not about one file.
    public let fileName: String?
    public let requestID: String?

    public init(kind: Kind, fileName: String?, requestID: String? = nil) {
        self.kind = kind
        self.fileName = fileName.map(ChatFileSafety.fileName)
        self.requestID = requestID
    }

    /// A failed upload. An upload has no effect until a message names it, so trying again is safe.
    init(uploading fileName: String, _ error: Error) {
        let failure = LoadFailure(error)
        self.init(kind: Self.kind(failure, status: ((error as? RelayFailure)?.relayError).flatMap(\.status)), fileName: fileName, requestID: failure.requestID)
    }

    private static func kind(_ failure: LoadFailure, status: Int?) -> Kind {
        if status == 413 || failure.code == "file_too_large" { return .tooLarge }
        if status == 415 || failure.code == "media_type_refused" { return .typeRefused }
        switch failure.kind {
        case .unsupported: return .unsupported
        case .offline: return .offline
        case .rateLimited: return .rateLimited
        case .signedOut: return .signedOut
        case .denied, .notMember, .notFound: return .refused
        case .invalid, .conflict, .unavailable, .unknown: return .failed
        }
    }
}

/// The files waiting beside a draft, within the bounds the server enforces again.
struct ChatAttachmentTray: Equatable {
    private(set) var files: [ChatDraftAttachment] = []

    var isEmpty: Bool { files.isEmpty }
    var room: Int { max(0, ChatFileSafety.maxFilesPerMessage - files.count) }

    /// Adds what fits, in order, and says why each of the others did not.
    mutating func add(_ new: [ChatDraftAttachment]) -> [ChatAttachmentProblem] {
        var problems: [ChatAttachmentProblem] = []
        for file in new {
            if file.data.isEmpty {
                problems.append(ChatAttachmentProblem(kind: .empty, fileName: file.fileName))
            } else if file.data.count > ChatFileSafety.maxUploadBytes {
                problems.append(ChatAttachmentProblem(kind: .tooLarge, fileName: file.fileName))
            } else if room == 0 {
                problems.append(ChatAttachmentProblem(kind: .tooMany, fileName: nil))
                break
            } else {
                files.append(file)
            }
        }
        return problems
    }

    mutating func remove(_ id: UUID) { files.removeAll { $0.id == id } }

    mutating func takeAll() -> [ChatDraftAttachment] {
        defer { files = [] }
        return files
    }
}
