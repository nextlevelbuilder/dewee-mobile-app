import DeweeCore
import Foundation

/// A report about one answer. Nothing leaves the device by itself: the person reads the exact text
/// first, then hands it to the support page or an app of their choice. Every part that quotes the
/// chat is off until the person turns it on.
public struct AnswerReport: Equatable, Sendable {
    public enum Reason: String, CaseIterable, Identifiable, Sendable {
        case harmful, offensive, wrong, privacy, other
        public var id: String { rawValue }
    }

    /// The headings of the report, in the person's language.
    public struct Labels: Equatable, Sendable {
        public var title: String
        public var reason: String
        public var note: String
        public var answer: String
        public var question: String
        public var details: String

        public init(title: String, reason: String, note: String, answer: String, question: String, details: String) {
            self.title = title
            self.reason = reason
            self.note = note
            self.answer = answer
            self.question = question
            self.details = details
        }
    }

    public var reason: Reason?
    public var note = ""
    public var includesAnswer = false
    public var includesQuestion = false
    public var includesDetails = false

    public let answer: String
    /// What the person asked before this answer, when it is on screen.
    public let question: String?
    /// The chat and message the server knows this answer by.
    let details: [String]

    public static let maximumNoteLength = 2000
    static let maximumExcerptLength = 4000

    public init(message: ChatMessage, question: String?, sessionKey: String?) {
        answer = ChatText.copied(message.content)
        self.question = question.map(ChatText.copied).flatMap { $0.isEmpty ? nil : $0 }
        details = [sessionKey.map { "chat \($0)" }, "message \(message.id)"].compactMap { $0 }
    }

    /// A reason is all that is needed.
    public var isReady: Bool { reason != nil }

    /// Exactly what is handed over, and so exactly what the preview shows.
    public func text(labels: Labels, reasonName: (Reason) -> String, appVersion: String) -> String {
        var parts = [labels.title]
        if let reason { parts.append("\(labels.reason): \(reasonName(reason))") }
        let written = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !written.isEmpty { parts.append("\(labels.note):\n\(ChatText.shortened(written, to: Self.maximumNoteLength))") }
        if includesQuestion, let question {
            parts.append("\(labels.question):\n\(ChatText.shortened(question, to: Self.maximumExcerptLength))")
        }
        if includesAnswer, !answer.isEmpty {
            parts.append("\(labels.answer):\n\(ChatText.shortened(answer, to: Self.maximumExcerptLength))")
        }
        if includesDetails {
            parts.append("\(labels.details):\n" + (details + ["app \(appVersion)"]).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}
