import DeweeCore
import DeweeFeatures
import SwiftUI
import UIKit

/// The person's own message, with the names of the files that went with it.
struct OwnMessageRow: View {
    let message: ChatMessage
    /// The app knows that this message never left the device.
    let isUnsent: Bool
    let sessionKey: String?
    let files: ChatFileOpener
    let quote: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                Text(verbatim: message.content)
                    .font(.body)
                    .foregroundStyle(theme.ink)
                    .textSelection(.enabled)
                    .padding(12)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 14))
                ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                    if files.opensOwnAttachments, let file = attachment.file {
                        DeliveredFileRow(
                            file: file, sessionKey: sessionKey, opener: files, isUnnamed: attachment.fileName == nil)
                    } else {
                        AttachmentName(attachment: attachment)
                    }
                }
                if isUnsent {
                    Text("Not sent").font(.footnote).foregroundStyle(theme.warning)
                } else {
                    DeliveryNote(delivery: message.delivery)
                }
            }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = ChatText.copied(message.content) } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button(action: quote) { Label("Quote", systemImage: "text.quote") }
        }
        // The download buttons stay reachable on their own.
        .accessibilityElement(children: opensAFile ? .contain : .combine)
        .accessibilityHint(Text("Your message"))
    }

    private var opensAFile: Bool {
        files.opensOwnAttachments && message.attachments.contains { $0.path != nil }
    }
}

private struct AttachmentName: View {
    let attachment: ChatAttachment
    @Environment(\.theme) private var theme

    var body: some View {
        Label {
            if let name = attachment.fileName { Text(verbatim: name) } else { Text("Attached file") }
        } icon: {
            Image(systemName: attachment.kind.systemImage).accessibilityHidden(true)
        }
        .font(.footnote)
        .foregroundStyle(theme.inkSecondary)
        .lineLimit(2)
    }
}

private struct DeliveryNote: View {
    let delivery: ChatMessage.Delivery
    @Environment(\.theme) private var theme

    var body: some View {
        switch delivery {
        case .stopped:
            Text("Stopped").font(.footnote).foregroundStyle(theme.inkSecondary)
        case .notConfirmed:
            Text("Not confirmed").font(.footnote).foregroundStyle(theme.warning)
        case .stored, .sent, .streaming:
            EmptyView()
        }
    }
}

/// An agent's answer: its text, the files it delivered, and what the person can do with it.
struct AnswerRow: View {
    let message: ChatMessage
    let agentName: String
    let sessionKey: String?
    let files: ChatFileOpener
    let quote: @MainActor () -> Void
    let report: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if message.content.isEmpty && message.delivery == .streaming {
                WorkingLabel()
            } else if !message.content.isEmpty {
                MarkdownText(text: message.content, files: message.files, opener: files, sessionKey: sessionKey)
            }
            ForEach(message.files) { file in
                DeliveredFileRow(file: file, sessionKey: sessionKey, opener: files)
            }
            DeliveryNote(delivery: message.delivery)
            if message.delivery != .streaming, !message.content.isEmpty || !message.files.isEmpty {
                AnswerActions(content: message.content, quote: quote, report: report)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: agentName))
    }
}

/// Shown until the first words arrive. After a few seconds it says that the work goes on.
private struct WorkingLabel: View {
    @State private var isSlow = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView()
            Text(isSlow ? "Still working on the server. You can open another chat in the meantime." : "Working…")
                .foregroundStyle(theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { isSlow = true }
        }
    }
}

private struct AnswerActions: View {
    let content: String
    let quote: @MainActor () -> Void
    let report: @MainActor () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            if !content.isEmpty {
                CopyButton(title: "Copy answer", text: ChatText.copied(content))
                button("Quote", systemImage: "text.quote", action: quote)
            }
            button("Report this answer", systemImage: "flag", action: report)
        }
        .foregroundStyle(theme.inkSecondary)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .frame(minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(Text(title))
    }
}

/// A file of the chat, delivered by the agent or attached by the person. The server is asked again every
/// time it is opened.
private struct DeliveredFileRow: View {
    let file: ChatFileRef
    let sessionKey: String?
    let opener: ChatFileOpener
    var isUnnamed = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { opener.open(file, sessionKey: sessionKey) } label: { label }
                .buttonStyle(.plain)
                .disabled(!opener.isOffered || isOpening)
                .accessibilityHint(opener.isOffered ? Text("Opens the file") : Text(verbatim: ""))
            if !opener.isOffered {
                note(ChatFileProblem.Kind.unsupported.sentence)
            } else if let problem = opener.problems[file.path] {
                note(problem.kind.sentence)
                if let requestID = problem.requestID { TechnicalDetails(requestID: requestID) }
            }
        }
        .padding(12)
        .frame(maxWidth: 420, alignment: .leading)
        .boxed(isControl: true)
    }

    private var isOpening: Bool { opener.openingPath == file.path }

    private var label: some View {
        HStack(spacing: 10) {
            Image(systemName: file.kind.systemImage)
                .foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if isUnnamed { Text("Attached file") } else { Text(verbatim: file.fileName) }
                }
                    .foregroundStyle(theme.ink)
                    .lineLimit(3)
                if let size = file.size {
                    Text(Int64(size), format: .byteCount(style: .file))
                        .font(.footnote)
                        .foregroundStyle(theme.inkSecondary)
                }
            }
            Spacer(minLength: 0)
            if isOpening { ProgressView().accessibilityLabel(Text("Opening…")) }
        }
        .frame(minHeight: theme.minimumTouchTarget)
        .contentShape(Rectangle())
    }

    private func note(_ sentence: LocalizedStringKey) -> some View {
        Text(sentence)
            .font(.footnote)
            .foregroundStyle(theme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A delivered file the app does not show itself. It is only handed on where the person chooses.
struct OpenedFileView: View {
    let file: OpenedChatFile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "doc")
                        .font(.largeTitle)
                        .foregroundStyle(theme.inkSecondary)
                        .accessibilityHidden(true)
                    Text(verbatim: file.fileName)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(Int64(file.size), format: .byteCount(style: .file))
                        .foregroundStyle(theme.inkSecondary)
                    Text("Dewee doesn't show this type of file. Save it or open it in another app only if you trust it.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ShareLink(item: file.url) {
                        Label("Save or share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: theme.minimumTouchTarget)
                    }
                    .filledButton()
                }
                .padding(24)
            }
            .background(theme.paper)
            .navigationTitle("File")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheetHeights()
    }
}
