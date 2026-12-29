import Foundation
import Observation

/// Text of the reply being written right now. It lives outside `Conversation` so that a new
/// token redraws one message, not the whole chat (ADR-0051). The view model copies it into
/// the conversation when the reply ends, stops, or the chat is saved or exported.
@MainActor
@Observable
public final class StreamingReply {
    public let messageID: UUID
    public private(set) var content = ""
    public private(set) var reasoning = ""

    init(messageID: UUID) {
        self.messageID = messageID
    }

    func append(content newContent: String, reasoning newReasoning: String) {
        if !newContent.isEmpty { content += newContent }
        if !newReasoning.isEmpty { reasoning += newReasoning }
    }
}
