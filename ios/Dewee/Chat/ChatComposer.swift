import DeweeCore
import DeweeFeatures
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The message being written, the files that go with it, and Send or Stop.
struct ChatComposer: View {
    @Bindable var conversation: ChatConversation
    let takesAttachments: Bool
    let placeholder: String
    var focus: FocusState<Bool>.Binding
    let send: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SuggestionChips(conversation: conversation) { focus.wrappedValue = true }
            if !conversation.attachmentProblems.isEmpty {
                AttachmentProblems(
                    problems: conversation.attachmentProblems, dismiss: { conversation.dismissAttachmentProblems() })
            }
            if !conversation.attachments.isEmpty {
                AttachmentList(
                    files: conversation.attachments, isUploading: conversation.phase == .uploading,
                    remove: { conversation.removeAttachment($0) })
            }
            HStack(alignment: .bottom, spacing: 4) {
                if takesAttachments { AttachMenu(conversation: conversation) }
                field
                if conversation.isRunning { stopButton } else { sendButton }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(theme.paper)
    }

    private var field: some View {
        TextField(placeholder, text: $conversation.draft, axis: .vertical)
            .lineLimit(1...6)
            .textFieldStyle(.plain)
            .padding(10)
            .frame(minHeight: theme.minimumTouchTarget)
            .boxed(isControl: true)
            .focused(focus)
            .accessibilityLabel(Text("Message"))
    }

    private var stopButton: some View {
        Button { conversation.stop() } label: { icon("stop.circle.fill") }
            .disabled(conversation.phase == .stopping)
            .accessibilityLabel(conversation.phase == .uploading ? Text("Stop sending") : Text("Stop reply"))
    }

    private var sendButton: some View {
        Button(action: send) { icon("arrow.up.circle.fill") }
            .disabled(!conversation.canSend)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(Text("Send"))
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title2)
            .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
            .contentShape(Rectangle())
    }
}

/// Follow-ups for the last answer. A tap only fills the composer.
private struct SuggestionChips: View {
    let conversation: ChatConversation
    let picked: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let offered = conversation.transcript.messages.isEmpty
            ? [] : conversation.suggestions.filter { !conversation.hasAsked($0.message) }
        if !offered.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(offered) { suggestion in
                        Button {
                            conversation.stage(suggestion.message)
                            picked()
                        } label: {
                            Text(suggestion.title)
                                .font(.callout)
                                .padding(.horizontal, 14)
                                .frame(minHeight: theme.minimumTouchTarget)
                                .boxed(Capsule(), isControl: true)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.ink)
                        .accessibilityHint(Text("Puts this into your message"))
                    }
                }
            }
            .contentMargins(.horizontal, 12, for: .scrollContent)
            .padding(.horizontal, -12)
        }
    }
}

private struct AttachmentList: View {
    let files: [ChatDraftAttachment]
    let isUploading: Bool
    let remove: (UUID) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isUploading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Uploading files…")
                }
                .font(.footnote)
                .foregroundStyle(theme.inkSecondary)
                .accessibilityElement(children: .combine)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(files) { file in chip(file) }
                }
            }
            .contentMargins(.horizontal, 12, for: .scrollContent)
            .padding(.horizontal, -12)
        }
    }

    private func chip(_ file: ChatDraftAttachment) -> some View {
        HStack(spacing: 4) {
            Image(systemName: file.kind.systemImage).accessibilityHidden(true)
            Text(verbatim: file.fileName)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 200)
            Button { remove(file.id) } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isUploading)
            .accessibilityLabel(Text("Remove \(file.fileName)"))
        }
        .font(.footnote)
        .foregroundStyle(theme.ink)
        .padding(.leading, 12)
        .boxed(isControl: true)
    }
}

private struct AttachmentProblems: View {
    let problems: [ChatAttachmentProblem]
    let dismiss: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(theme.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    Text(verbatim: problem.sentence)
                        .font(.footnote)
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let requestID = problem.requestID { TechnicalDetails(requestID: requestID) }
                }
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Dismiss"))
        }
        .accessibilityElement(children: .contain)
    }
}

/// Photos and files from the system pickers, which need no permission.
private struct AttachMenu: View {
    let conversation: ChatConversation

    @State private var choosesPhotos = false
    @State private var choosesFiles = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var isReading = false
    @Environment(\.theme) private var theme

    var body: some View {
        Menu {
            Button { choosesPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            Button { choosesFiles = true } label: { Label("Files", systemImage: "folder") }
        } label: {
            icon
        }
        .disabled(isReading || conversation.attachmentRoom == 0 || conversation.phase == .uploading)
        .accessibilityLabel(isReading ? Text("Adding files…") : Text("Add photos or files"))
        .photosPicker(
            isPresented: $choosesPhotos, selection: $photos, maxSelectionCount: max(1, conversation.attachmentRoom),
            matching: .images, preferredItemEncoding: .compatible)
        .fileImporter(isPresented: $choosesFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            read(result)
        }
        .onChange(of: photos) { _, chosen in
            guard !chosen.isEmpty else { return }
            photos = []
            add { _ in await ChatAttachmentReader.photos(chosen) }
        }
    }

    private var icon: some View {
        Group {
            if isReading { ProgressView() } else { Image(systemName: "plus").font(.title3) }
        }
        .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
        .contentShape(Rectangle())
    }

    private func read(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            add { room in await ChatAttachmentReader.files(at: urls, limit: room) }
        case .failure:
            conversation.dismissAttachmentProblems()
            conversation.reportAttachmentProblems([ChatAttachmentProblem(kind: .unreadable, fileName: nil)])
        }
    }

    private func add(_ read: @escaping @Sendable (Int) async -> ChatAttachmentReader.Chosen) {
        let conversation = conversation
        let room = conversation.attachmentRoom
        isReading = true
        Task {
            let chosen = await read(room)
            isReading = false
            conversation.dismissAttachmentProblems()
            conversation.attach(chosen.files)
            conversation.reportAttachmentProblems(chosen.problems)
        }
    }
}
