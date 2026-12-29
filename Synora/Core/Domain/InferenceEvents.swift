import Foundation

/// Provider-agnostic chat turn sent to an `InferenceProvider`.
public struct InferenceMessage: Codable, Hashable, Sendable {
    public let role: MessageRole
    public let content: String
    public let attachments: [MessageAttachment]

    public init(role: MessageRole, content: String, attachments: [MessageAttachment] = []) {
        self.role = role
        self.content = content
        self.attachments = attachments
    }
}

/// Normalized inference request dispatched through `InferenceProvider`.
public struct InferenceRequest: Sendable {
    public let requestID: UUID
    public let conversationID: UUID?
    public let modelID: ModelID
    public let messages: [InferenceMessage]
    public let settings: GenerationSettings

    public init(
        requestID: UUID = UUID(),
        conversationID: UUID? = nil,
        modelID: ModelID,
        messages: [InferenceMessage],
        settings: GenerationSettings
    ) {
        self.requestID = requestID
        self.conversationID = conversationID
        self.modelID = modelID
        self.messages = messages
        self.settings = settings
    }
}

/// Extensibility point for future tool calling (Phase 5 / ADR-0023).
public struct ToolCallDelta: Hashable, Sendable {
    public let callID: String
    public let name: String?
    public let argumentsFragment: String

    public init(callID: String, name: String? = nil, argumentsFragment: String) {
        self.callID = callID
        self.name = name
        self.argumentsFragment = argumentsFragment
    }
}

/// Unified streaming event model across all local and cloud providers (ADR-0009).
public enum InferenceEvent: Sendable {
    case started(requestID: UUID)
    case modelLoading(status: String)
    case textDelta(String)
    case reasoningDelta(String)
    case toolCallDelta(ToolCallDelta)
    case usage(TokenUsage)
    case completed(metrics: InferenceMetrics)
    case cancelled
}

/// Structured, user-actionable errors normalized across providers and runtimes.
public enum InferenceError: LocalizedError, Equatable, Sendable {
    case localOnlyModeBlocked(providerName: String)
    case localToCloudAuthorizationRequired(providerName: String)
    case providerNotConfigured(providerName: String)
    case missingCredentials(providerName: String)
    case invalidEndpoint(String)
    case runtimeUnavailable(String)
    case authenticationFailed(providerName: String, detail: String?)
    case rateLimited(providerName: String, retryAfterSeconds: Int?)
    case networkUnavailable(detail: String)
    case timeout(detail: String)
    case httpError(statusCode: Int, message: String)
    case decodingError(detail: String)
    case cancelled
    case modelNotFound(String)
    case unsupportedCapability(String)

    public var errorDescription: String? {
        switch self {
        case .localOnlyModeBlocked(let provider):
            "Strict Local-Only Mode is active. Requests to \(provider) are blocked."
        case .localToCloudAuthorizationRequired(let provider):
            "Explicit authorization is required before sending local conversation history to \(provider)."
        case .providerNotConfigured(let provider):
            "\(provider) is not configured or enabled."
        case .missingCredentials(let provider):
            "No API key is stored in macOS Keychain for \(provider)."
        case .invalidEndpoint(let detail):
            "Invalid endpoint URL: \(detail)"
        case .runtimeUnavailable(let detail):
            "Local inference runtime is unavailable: \(detail)"
        case .authenticationFailed(let provider, let detail):
            if let detail, !detail.isEmpty {
                "Authentication failed for \(provider): \(detail)"
            } else {
                "Authentication failed for \(provider). Verify your API key in Providers."
            }
        case .rateLimited(let provider, let retry):
            if let retry {
                "\(provider) rate limit reached. Retry after \(retry)s."
            } else {
                "\(provider) rate limit reached. Please wait before retrying."
            }
        case .networkUnavailable(let detail):
            "Network unavailable: \(detail)"
        case .timeout(let detail):
            "Request timed out: \(detail)"
        case .httpError(let code, let message):
            "Provider returned HTTP \(code): \(message)"
        case .decodingError(let detail):
            "Failed to decode provider response: \(detail)"
        case .cancelled:
            "Generation was cancelled."
        case .modelNotFound(let name):
            "Model '\(name)' was not found."
        case .unsupportedCapability(let detail):
            "Unsupported capability: \(detail)"
        }
    }

    /// Never automatically retry potentially billable cloud failures.
    public var isSafeToAutoRetry: Bool {
        false
    }
}
