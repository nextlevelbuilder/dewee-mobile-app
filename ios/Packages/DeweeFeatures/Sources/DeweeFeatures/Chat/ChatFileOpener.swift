import DeweeAuth
import DeweeCore
import DeweeNetworking
import Foundation
import Observation

/// Why a delivered file did not open.
public struct ChatFileProblem: Error, Equatable, Sendable {
    public enum Kind: Equatable, Sendable, CaseIterable {
        case denied, gone, tooLarge, unsupported, offline, rateLimited, signedOut
        /// It arrived but could not be written on this device.
        case notSaved
        case failed
    }

    public let kind: Kind
    public let requestID: String?

    init(kind: Kind, requestID: String? = nil) {
        self.kind = kind
        self.requestID = requestID
    }

    init(_ error: Error) {
        let failure = LoadFailure(error)
        let relay = (error as? RelayFailure)?.relayError
        var kind: Kind
        switch failure.kind {
        case .denied, .notMember: kind = .denied
        case .notFound: kind = .gone
        case .unsupported: kind = .unsupported
        case .offline: kind = .offline
        case .rateLimited: kind = .rateLimited
        case .signedOut: kind = .signedOut
        case .invalid, .conflict, .unavailable, .unknown: kind = .failed
        }
        if case .responseTooLarge? = relay { kind = .tooLarge }
        if relay?.status == 413 || failure.code == "file_too_large" { kind = .tooLarge }
        self.init(kind: kind, requestID: failure.requestID)
    }
}

/// A delivered file on this device for as long as the person looks at it.
public struct OpenedChatFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let fileName: String
    public let size: Int
    /// Only pictures, PDF and plain text are shown here. Anything else can be saved or shared, and
    /// the person decides which app opens it.
    public let isPreviewable: Bool
}

/// Opens files agents delivered. Every opening asks the server again, so a file is shown only while
/// the person may still see it. The copy is removed when they are done, and with the workspace.
@MainActor
@Observable
public final class ChatFileOpener {
    /// The file being fetched, by its path.
    public private(set) var openingPath: String?
    public private(set) var problems: [String: ChatFileProblem] = [:]
    public private(set) var opened: OpenedChatFile?

    private let services: ChatServices
    private let directory: URL
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    init(services: ChatServices, root: URL = FileManager.default.temporaryDirectory) {
        self.services = services
        _ = Self.leftoversRemoved
        directory = root.appendingPathComponent(Self.folderName, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    static let folderName = "dewee-chat-files"

    /// Whether this server opens delivered files at all.
    public var isOffered: Bool { services.supports.chatFiles }

    /// Whether files the person attached themselves can be downloaded again here.
    public var opensOwnAttachments: Bool { isOffered && services.ownAttachments.isUsable }

    public func open(_ file: ChatFileRef, sessionKey: String?) {
        guard isOffered, let sessionKey else {
            problems[file.path] = ChatFileProblem(kind: .unsupported)
            return
        }
        request += 1
        let current = request
        task?.cancel()
        discardCopy()
        problems[file.path] = nil
        openingPath = file.path
        task = Task { [weak self] in await self?.fetch(file, sessionKey: sessionKey, request: current) }
    }

    /// The person closed the file.
    public func discard() {
        request += 1
        task?.cancel()
        openingPath = nil
        discardCopy()
    }

    /// The file as Quick Look binds it. Clearing it closes the file.
    public var previewed: URL? {
        get { opened.flatMap { $0.isPreviewable ? $0.url : nil } }
        set { if newValue == nil, opened?.isPreviewable == true { discard() } }
    }

    /// A file that is handed on instead of shown. Clearing it closes the file.
    public var handedOn: OpenedChatFile? {
        get { opened.flatMap { $0.isPreviewable ? nil : $0 } }
        set { if newValue == nil, opened?.isPreviewable == false { discard() } }
    }

    func close() {
        discard()
        problems = [:]
    }

    /// Copies an earlier run of the app left behind when it was ended are removed once per run.
    private static let leftoversRemoved: Void = {
        try? FileManager.default.removeItem(
            at: FileManager.default.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true))
    }()

    private func fetch(_ file: ChatFileRef, sessionKey: String, request current: Int) async {
        do {
            let content = try await services.client.openChatFile(
                workspaceID: services.workspaceID, sessionKey: sessionKey, file: file, tokens: services.tokens)
            // A file that arrives after the person left, or after the workspace closed, is dropped.
            guard current == request else { return }
            openingPath = nil
            opened = try save(content)
        } catch is SaveFailed {
            problems[file.path] = ChatFileProblem(kind: .notSaved)
        } catch {
            guard current == request else { return }
            openingPath = nil
            problems[file.path] = ChatFileProblem(error)
        }
    }

    private struct SaveFailed: Error {}

    private func save(_ content: ChatFileContent) throws -> OpenedChatFile {
        let id = UUID()
        let isPreviewable = Self.isPreviewable(content)
        let name = Self.diskName(isPreviewable ? Self.previewName(content) : content.fileName)
        let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(name, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            try content.data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try content.data.write(to: url, options: [.atomic])
            #endif
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw SaveFailed()
        }
        return OpenedChatFile(id: id, url: url, fileName: name, size: content.data.count, isPreviewable: isPreviewable)
    }

    private func discardCopy() {
        opened = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// A picture must also start like the picture it claims to be.
    static func isPreviewable(_ content: ChatFileContent) -> Bool {
        if content.contentType.hasPrefix("image/") { return content.isDisplayableImage }
        return extensions[content.contentType] != nil
    }

    /// The preview picks how to show a file by its ending, so the ending must agree with the type the
    /// server gave: `page.html` served as plain text is shown as plain text, never as a page.
    static func previewName(_ content: ChatFileContent) -> String {
        guard let allowed = extensions[content.contentType] else { return content.fileName }
        let ending = (content.fileName as NSString).pathExtension.lowercased()
        return allowed.contains(ending) ? content.fileName : "\(content.fileName).\(allowed[0])"
    }

    /// File systems count bytes, and an accented letter is two or three of them.
    static func diskName(_ name: String) -> String {
        let limit = 200
        guard name.utf8.count > limit else { return name }
        let ending = (name as NSString).pathExtension
        let kept = ending.isEmpty || ending.utf8.count > 16 ? "" : ".\(ending)"
        var stem = String(name.dropLast(kept.count))
        while stem.utf8.count + kept.utf8.count > limit { stem.removeLast() }
        return stem + kept
    }

    private static let extensions: [String: [String]] = [
        "image/png": ["png"], "image/jpeg": ["jpg", "jpeg"], "image/gif": ["gif"], "image/webp": ["webp"],
        "application/pdf": ["pdf"], "text/plain": ["txt", "log"], "text/markdown": ["md", "markdown", "txt"],
        "text/csv": ["csv", "txt"],
    ]
}
