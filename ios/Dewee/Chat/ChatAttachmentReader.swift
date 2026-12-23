import DeweeCore
import DeweeFeatures
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Reads the photos and files a person chose, away from the main actor. The system pickers hand
/// over only what was chosen, so the app asks for no photo or file permission.
enum ChatAttachmentReader {
    struct Chosen: Sendable {
        var files: [ChatDraftAttachment] = []
        var problems: [ChatAttachmentProblem] = []
    }

    static func files(at urls: [URL], limit: Int) async -> Chosen {
        var chosen = Chosen()
        for url in urls.prefix(limit) {
            do {
                chosen.files.append(try read(url))
            } catch let problem as ChatAttachmentProblem {
                chosen.problems.append(problem)
            } catch {
                chosen.problems.append(ChatAttachmentProblem(kind: .unreadable, fileName: url.lastPathComponent))
            }
        }
        if urls.count > limit { chosen.problems.append(ChatAttachmentProblem(kind: .tooMany, fileName: nil)) }
        return chosen
    }

    static func photos(_ items: [PhotosPickerItem]) async -> Chosen {
        var chosen = Chosen()
        for (index, item) in items.enumerated() {
            let name = String(localized: "Photo \(index + 1)")
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                chosen.problems.append(ChatAttachmentProblem(kind: .unreadable, fileName: name))
                continue
            }
            let type = imageType(of: data) ?? item.supportedContentTypes.first
            chosen.files.append(ChatDraftAttachment(
                fileName: "photo-\(index + 1).\(type?.preferredFilenameExtension ?? "jpg")",
                mimeType: type?.preferredMIMEType ?? "application/octet-stream", data: data))
        }
        return chosen
    }

    /// The size is checked before the file is read into memory. The coordinator fetches a file that
    /// is still in the cloud.
    private static func read(_ url: URL) throws -> ChatDraftAttachment {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        var coordinationError: NSError?
        var result: Result<ChatDraftAttachment, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { actual in
            result = Result {
                let values = try actual.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
                guard values.isRegularFile == true else { throw ChatAttachmentProblem(kind: .unreadable, fileName: name) }
                guard (values.fileSize ?? 0) <= ChatFileSafety.maxUploadBytes else {
                    throw ChatAttachmentProblem(kind: .tooLarge, fileName: name)
                }
                return ChatDraftAttachment(
                    fileName: name, mimeType: values.contentType?.preferredMIMEType ?? "application/octet-stream",
                    data: try Data(contentsOf: actual))
            }
        }
        guard let result else { throw ChatAttachmentProblem(kind: .unreadable, fileName: name) }
        return try result.get()
    }

    /// The picker may convert a photo, so the bytes decide its type, not the library's record.
    private static func imageType(of data: Data) -> UTType? {
        let types: [UTType] = [.jpeg, .png, .gif, .webP]
        return types.first { type in
            type.preferredMIMEType.map { ChatFileSafety.isRasterImage(data, contentType: $0) } ?? false
        }
    }
}
