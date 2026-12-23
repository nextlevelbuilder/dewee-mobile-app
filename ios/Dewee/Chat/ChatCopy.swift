import DeweeCore
import DeweeFeatures
import SwiftUI

extension AIConsentStore: ChatAIConsent {}

// The words for what chat reports, in one place.

extension ChatAttachmentProblem {
    var sentence: String {
        let name = fileName ?? String(localized: "This file")
        switch kind {
        case .tooMany: return String(localized: "A message can carry up to 10 files. The rest weren't added.")
        case .tooLarge: return String(localized: "\(name) is larger than 10 MB, so it wasn't added.")
        case .empty: return String(localized: "\(name) is empty, so it wasn't added.")
        case .unreadable: return String(localized: "\(name) couldn't be read on this device.")
        case .unsupported: return String(localized: "This server doesn't take files in chat.")
        case .typeRefused: return String(localized: "The server doesn't take this type of file: \(name). Remove it, then send again.")
        case .refused: return String(localized: "You can't add files in this chat. Your message wasn't sent.")
        case .rateLimited: return String(localized: "Too many files right now. Your message wasn't sent. Wait a moment, then send again.")
        case .offline: return String(localized: "You're offline. Your message and files are kept here.")
        case .signedOut: return String(localized: "Your sign-in ended. Your message wasn't sent.")
        case .failed: return String(localized: "\(name) couldn't be uploaded. Your message wasn't sent.")
        }
    }
}

extension ChatFileProblem.Kind {
    var sentence: LocalizedStringKey {
        switch self {
        case .denied: "You no longer have access to this file."
        case .gone: "This file is no longer available."
        case .tooLarge: "This file is too large to open here. Open it in Dewee on the web."
        case .unsupported: "This server can't open files in the app. Open it in Dewee on the web."
        case .offline: "You're offline. Connect, then open the file again."
        case .rateLimited: "Too many files opened right now. Wait a moment, then try again."
        case .signedOut: "Your sign-in ended. Sign in again to open this file."
        case .notSaved: "The file couldn't be saved on this device. Check its free space, then try again."
        case .failed: "The file couldn't be opened. Try again."
        }
    }
}

extension ChatFileKind {
    var systemImage: String {
        switch self {
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        default: "doc"
        }
    }
}

extension ChatCallout {
    var title: LocalizedStringKey {
        switch self {
        case .note: "Note"
        case .tip: "Tip"
        case .important: "Important"
        case .warning: "Warning"
        case .caution: "Caution"
        }
    }

    var systemImage: String {
        switch self {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .note, .tip, .important: theme.accent
        case .warning: theme.warning
        case .caution: theme.danger
        }
    }
}

extension ChatSuggestion {
    /// The words on the chip.
    var title: LocalizedStringKey {
        switch self {
        case .summarizeText: "Summarize a text"
        case .draftMessage: "Draft a message"
        case .planWeek: "Plan my week"
        case .explainTopic: "Explain a topic"
        case .shorter: "Make it shorter"
        case .nextSteps: "List the next steps"
        case .explainCode: "Explain the code"
        case .summarizeTable: "Sum up the table"
        }
    }

    /// What picking it writes into the composer.
    var message: String {
        switch self {
        case .summarizeText: String(localized: "Summarize this text in a few short points: ")
        case .draftMessage: String(localized: "Help me write a short, friendly message about: ")
        case .planWeek: String(localized: "Help me plan my week. Ask me about my priorities first.")
        case .explainTopic: String(localized: "Explain this in plain words: ")
        case .shorter: String(localized: "Make that shorter and keep only what matters.")
        case .nextSteps: String(localized: "Turn that into a short list of next steps, in order.")
        case .explainCode: String(localized: "Explain that code step by step.")
        case .summarizeTable: String(localized: "What are the main points in that table?")
        }
    }
}

extension AnswerReport.Reason {
    var name: String {
        switch self {
        case .harmful: String(localized: "Harmful or dangerous")
        case .offensive: String(localized: "Offensive or hateful")
        case .wrong: String(localized: "Wrong or misleading")
        case .privacy: String(localized: "Shares private information")
        case .other: String(localized: "Something else")
        }
    }
}
