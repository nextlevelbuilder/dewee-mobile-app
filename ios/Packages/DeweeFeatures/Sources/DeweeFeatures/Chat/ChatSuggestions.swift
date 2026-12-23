import DeweeCore
import Foundation

/// Ready-made messages a person can start from. Chosen on the device by fixed rules from what is on
/// screen: no model is asked and nothing is sent. Picking one only fills the empty composer.
public enum ChatSuggestion: String, CaseIterable, Identifiable, Sendable {
    // For a chat that has no messages yet.
    case summarizeText, draftMessage, planWeek, explainTopic
    // For the last answer.
    case shorter, nextSteps, explainCode, summarizeTable

    public var id: String { rawValue }

    static let maximum = 3
    static let longAnswer = 900

    /// - Parameter isFresh: no message was sent in this chat.
    static func offered(isFresh: Bool, lastAnswer: ChatMessage?) -> [ChatSuggestion] {
        if isFresh { return [.summarizeText, .draftMessage, .planWeek, .explainTopic] }
        // Only a finished answer is something to follow up on.
        guard let answer = lastAnswer, answer.role == .assistant, answer.delivery == .stored || answer.delivery == .sent else { return [] }
        let text = answer.content.trimmingCharacters(in: .whitespacesAndNewlines)
        // The agent asked something: the answer is the person's own.
        guard !text.isEmpty, !text.hasSuffix("?") else { return [] }
        var offered: [ChatSuggestion] = []
        let blocks = ChatMarkdown.blocks(text)
        if blocks.contains(where: { if case .table = $0 { true } else { false } }) { offered.append(.summarizeTable) }
        if blocks.contains(where: { if case .code = $0 { true } else { false } }) { offered.append(.explainCode) }
        if text.count > longAnswer { offered.append(.shorter) }
        if blocks.contains(where: { if case .list = $0 { true } else { false } }) { offered.append(.nextSteps) }
        return Array(offered.prefix(maximum))
    }
}
