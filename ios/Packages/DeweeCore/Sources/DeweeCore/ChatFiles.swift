import Foundation

public enum ChatFileKind: String, WireEnum, CaseIterable {
    case image, video, audio, document, unknown

    /// For a kind new to this app: what the content type says, else a document.
    static func reading(_ raw: String?, mimeType: String) -> ChatFileKind {
        let kind = ChatFileKind(wire: raw)
        guard kind == .unknown else { return kind }
        let major = mimeType.split(separator: "/").first.map { $0.lowercased() }
        switch major {
        case "image": return .image
        case "video": return .video
        case "audio": return .audio
        default: return .document
        }
    }
}

/// A file an agent delivered in a chat.
public struct ChatFileRef: Decodable, Equatable, Hashable, Identifiable, Sendable {
    /// Opaque; sent to the open route exactly as received.
    public let path: String
    /// Safe to show and to save under.
    public let fileName: String
    public let mimeType: String
    public let kind: ChatFileKind
    /// Bytes, when the server knows.
    public let size: Int?

    public var id: String { path }

    enum CodingKeys: String, CodingKey {
        case path, kind, size
        case fileName = "filename"
        case mimeType = "mime_type"
    }

    /// Refuses a path that is not one of the relay's own file references.
    public init?(path: String, fileName: String, mimeType: String, kind: ChatFileKind, size: Int? = nil) {
        guard ChatFileSafety.isAgentFilePath(path) else { return nil }
        self.path = path
        self.fileName = ChatFileSafety.fileName(fileName)
        self.mimeType = mimeType
        self.kind = kind
        self.size = size.flatMap { $0 >= 0 ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mimeType = try container.decode(String.self, forKey: .mimeType)
        guard let file = ChatFileRef(
            path: try container.decode(String.self, forKey: .path),
            fileName: try container.decode(String.self, forKey: .fileName),
            mimeType: mimeType,
            kind: .reading(try container.decode(String.self, forKey: .kind), mimeType: mimeType),
            size: container.readable(Int.self, .size)
        ) else {
            throw DecodingError.dataCorruptedError(forKey: .path, in: container, debugDescription: "not a chat file reference")
        }
        self = file
    }
}

/// A file the person attached to their own message: what to show and, when the server kept a copy,
/// the reference that opens it again.
public struct ChatAttachment: Decodable, Equatable, Hashable, Sendable {
    /// Nil when the file had no name that can be shown.
    public let fileName: String?
    public let mimeType: String
    public let kind: ChatFileKind
    public let size: Int?
    /// Opaque; sent to the open route with the chat's key, exactly as received.
    public let path: String?

    enum CodingKeys: String, CodingKey {
        case kind, size, path
        case fileName = "filename"
        case mimeType = "mime_type"
    }

    public init(fileName: String?, mimeType: String, kind: ChatFileKind, size: Int? = nil, path: String? = nil) {
        self.path = path.flatMap { ChatFileSafety.isAgentFilePath($0) ? $0 : nil }
        self.fileName = fileName.map(ChatFileSafety.shownFileName).flatMap { $0.isEmpty ? nil : $0 }
        self.mimeType = mimeType
        self.kind = kind
        self.size = size.flatMap { $0 >= 0 ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let mimeType = try container.decode(String.self, forKey: .mimeType)
        self.init(
            fileName: container.readable(String.self, .fileName),
            mimeType: mimeType,
            kind: .reading(try container.decode(String.self, forKey: .kind), mimeType: mimeType),
            size: container.readable(Int.self, .size),
            path: container.readable(String.self, .path)
        )
    }

    /// The file to open again; nil when the server gave no reference.
    public var file: ChatFileRef? {
        path.flatMap { ChatFileRef(path: $0, fileName: fileName ?? "", mimeType: mimeType, kind: kind, size: size) }
    }
}

/// An uploaded file, as `POST /chat/media` answers it and as a message sends it back.
public struct ChatMediaUpload: Codable, Equatable, Hashable, Sendable {
    /// Opaque; sent back exactly as received.
    public let path: String
    public let fileName: String
    public let mimeType: String?

    enum CodingKeys: String, CodingKey {
        case path
        case fileName = "filename"
        case mimeType = "mime_type"
    }

    public init(path: String, fileName: String, mimeType: String?) {
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
    }

    /// The upload fits the bounds a message may carry.
    public var isSendable: Bool {
        !path.isEmpty && path.utf8.count <= ChatFileSafety.maxPathBytes
            && !fileName.isEmpty && fileName.utf16.count <= ChatFileSafety.maxFileNameLength
            && (mimeType.map { !$0.isEmpty && $0.utf8.count <= 127 } ?? true)
    }
}

/// Body of `POST /chat/files/open`.
public struct ChatFileOpenRequest: Encodable, Equatable, Sendable {
    public let sessionKey: String
    public let path: String

    enum CodingKeys: String, CodingKey {
        case path
        case sessionKey = "session_key"
    }

    public init(sessionKey: String, path: String) {
        self.sessionKey = sessionKey
        self.path = path
    }
}

/// The bytes of an opened file with a name and type that are safe to use.
public struct ChatFileContent: Equatable, Sendable {
    public let data: Data
    public let fileName: String
    /// One of the types that only display. Anything else is `application/octet-stream`.
    public let contentType: String

    public init(data: Data, fileName: String, contentType: String) {
        self.data = data
        self.fileName = fileName
        self.contentType = contentType
    }

    /// An image this app may decode: a raster type whose bytes carry that type's signature.
    public var isDisplayableImage: Bool {
        data.count <= ChatFileSafety.maxImageBytes && ChatFileSafety.isRasterImage(data, contentType: contentType)
    }
}

/// Bounds and name rules for files that go into or come out of a chat.
public enum ChatFileSafety {
    public static let maxUploadBytes = 10 * 1024 * 1024
    public static let maxFilesPerMessage = 10
    public static let maxFileBytes = 50 * 1024 * 1024
    public static let maxImageBytes = 10 * 1024 * 1024
    public static let maxFilesPerReply = 20
    public static let maxPathBytes = 1024
    /// UTF-16 units.
    public static let maxFileNameLength = 255
    static let fallbackFileName = "file"
    static let octetStream = "application/octet-stream"

    /// The last path component without characters that could change where a file lands or what its
    /// name appears to be. Always usable: `file` when nothing is left.
    public static func fileName(_ raw: String) -> String {
        let shown = shownFileName(raw)
        return shown.isEmpty ? fallbackFileName : shown
    }

    /// Same as `fileName`, but empty when nothing is left.
    public static func shownFileName(_ raw: String) -> String {
        let last = raw.unicodeScalars.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }.last ?? Substring().unicodeScalars
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: last.filter { !isUnsafe($0) })
        let clean = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean == "." || clean == ".." ? "" : shortened(clean)
    }

    /// Cuts between characters and keeps a short extension.
    private static func shortened(_ name: String) -> String {
        guard name.utf16.count > maxFileNameLength else { return name }
        var ending = ""
        if let dot = name.lastIndex(of: "."), dot != name.startIndex, name[dot...].utf16.count <= 16 {
            ending = String(name[dot...])
        }
        let room = maxFileNameLength - ending.utf16.count
        var stem = ""
        var used = 0
        for character in name.dropLast(ending.count) {
            let width = String(character).utf16.count
            guard used + width <= room else { break }
            stem.append(character)
            used += width
        }
        return stem + ending
    }

    /// The same without the path separators, which text may hold.
    static func isUnsafeInText(_ scalar: Unicode.Scalar) -> Bool {
        scalar != "/" && scalar != "\\" && isUnsafe(scalar)
    }

    /// Controls, path separators, and format characters that reorder or hide text. The joiners that
    /// scripts and emoji need are kept.
    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x2F, 0x5C, 0xAD, 0x061C, 0x180E, 0x200B, 0x200E, 0x200F,
             0x2028...0x202E, 0x2060...0x2064, 0x2066...0x206F, 0xFEFF, 0xFFF9...0xFFFB,
             0xE0001, 0xE0020...0xE007F:
            return true
        default:
            return false
        }
    }

    /// True for a reference the relay itself gave: under its file root, and unable to climb out of
    /// it even after percent-decoding.
    public static func isAgentFilePath(_ path: String) -> Bool {
        let prefix = "/v1/files/"
        guard path.hasPrefix(prefix), path.utf8.count > prefix.utf8.count, path.utf8.count <= maxPathBytes,
              isPlainPath(path, allowsSpace: false),
              let decoded = path.removingPercentEncoding, isPlainPath(decoded, allowsSpace: true) else { return false }
        func segments(_ text: String) -> Int { text.split(separator: "/", omittingEmptySubsequences: false).count }
        return segments(path) == segments(decoded)
    }

    private static func isPlainPath(_ path: String, allowsSpace: Bool) -> Bool {
        !path.contains("..") && !path.contains("//") && path.unicodeScalars.allSatisfy {
            $0.value >= (allowsSpace ? 0x20 : 0x21) && !(0x7F...0x9F).contains($0.value)
                && $0 != "\\" && $0 != "?" && $0 != "#"
        }
    }

    private static let passiveTypes: Set<String> = [
        "image/png", "image/jpeg", "image/gif", "image/webp", "application/pdf",
        "text/plain", "text/markdown", "text/csv",
    ]

    /// The type without parameters when it is one that only displays; `application/octet-stream`
    /// otherwise, so nothing that can run is ever opened as itself.
    public static func contentType(_ header: String?) -> String {
        let type = header?.split(separator: ";", omittingEmptySubsequences: false).first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        return passiveTypes.contains(type) ? type : octetStream
    }

    /// The bytes start as the named raster type does.
    public static func isRasterImage(_ data: Data, contentType: String) -> Bool {
        let head = [UInt8](data.prefix(12))
        func starts(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
            head.count >= offset + bytes.count && Array(head[offset..<(offset + bytes.count)]) == bytes
        }
        switch contentType {
        case "image/png": return starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        case "image/jpeg": return starts([0xFF, 0xD8, 0xFF])
        case "image/gif": return starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8))
        case "image/webp": return starts(Array("RIFF".utf8)) && starts(Array("WEBP".utf8), at: 8)
        default: return false
        }
    }

    /// The safe file name of a `Content-Disposition` header: `filename*` first, then `filename`.
    public static func dispositionFileName(_ header: String?) -> String? {
        guard let header else { return nil }
        var plain: String?
        for part in headerParameters(header) {
            guard let equals = part.firstIndex(of: "=") else { continue }
            let name = part[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            let value = part[part.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if name == "filename*", value.lowercased().hasPrefix("utf-8'") {
                let pieces = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if pieces.count == 3, let decoded = String(pieces[2]).removingPercentEncoding, !decoded.isEmpty {
                    return fileName(decoded)
                }
            } else if name == "filename", plain == nil {
                plain = unquoted(value)
            }
        }
        return plain.flatMap { $0.isEmpty ? nil : fileName($0) }
    }

    /// Splits on `;` outside quotes.
    private static func headerParameters(_ header: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quoted = false
        var escaped = false
        for character in header {
            if escaped { current.append(character); escaped = false; continue }
            if quoted, character == "\\" { current.append(character); escaped = true; continue }
            if character == "\"" { quoted.toggle() }
            if character == ";", !quoted { parts.append(current); current = ""; continue }
            current.append(character)
        }
        parts.append(current)
        return parts
    }

    private static func unquoted(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
        var result = ""
        var escaped = false
        for character in value.dropFirst().dropLast() {
            if !escaped, character == "\\" { escaped = true; continue }
            result.append(character)
            escaped = false
        }
        return result
    }
}
