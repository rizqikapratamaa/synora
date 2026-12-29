import Foundation

/// Documented heuristic context token estimator (ADR-0011).
/// Always explicitly labeled as approximate unless provider-reported counts are available.
public enum TokenEstimator {
    /// Approximate characters per token for English/code mixed text (~4 chars/token).
    public static let approximateCharsPerToken: Double = 4.0
    /// Framing overhead per chat turn (role headers, structural delimiters).
    public static let perMessageOverheadTokens: Int = 6
    /// Base request framing overhead.
    public static let basePromptOverheadTokens: Int = 4

    public static func estimateTokens(for text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return max(1, Int(ceil(Double(text.utf8.count) / approximateCharsPerToken)))
    }

    public static func estimateConversationTokens(
        systemPrompt: String,
        messages: [InferenceMessage]
    ) -> Int {
        var total = basePromptOverheadTokens
        if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            total += estimateTokens(for: systemPrompt) + perMessageOverheadTokens
        }
        for msg in messages {
            total += estimateTokens(for: msg.content) + perMessageOverheadTokens
        }
        return total
    }
}
