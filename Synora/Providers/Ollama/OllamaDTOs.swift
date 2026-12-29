import Foundation

// MARK: - Verified Ollama REST API DTOs (docs.ollama.com/api)

public struct OllamaVersionResponse: Codable, Sendable {
    public let version: String
}

public struct OllamaTagsResponse: Codable, Sendable {
    public let models: [OllamaTagModel]
}

public struct OllamaTagModel: Codable, Sendable {
    public let name: String
    public let model: String?
    public let modifiedAt: String?
    public let size: Int64?
    public let digest: String?
    public let details: OllamaModelDetails?

    enum CodingKeys: String, CodingKey {
        case name, model, size, digest, details
        case modifiedAt = "modified_at"
    }
}

public struct OllamaModelDetails: Codable, Sendable {
    public let parentModel: String?
    public let format: String?
    public let family: String?
    public let families: [String]?
    public let parameterSize: String?
    public let quantizationLevel: String?

    enum CodingKeys: String, CodingKey {
        case format, family, families
        case parentModel = "parent_model"
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }
}

public struct OllamaPSResponse: Codable, Sendable {
    public let models: [OllamaRunningModel]
}

public struct OllamaRunningModel: Codable, Sendable {
    public let name: String
    public let model: String?
    public let size: Int64?
    public let digest: String?
    public let details: OllamaModelDetails?
    public let expiresAt: String?
    public let sizeVRAM: Int64?
    public let contextLength: Int?

    enum CodingKeys: String, CodingKey {
        case name, model, size, digest, details
        case expiresAt = "expires_at"
        case sizeVRAM = "size_vram"
        case contextLength = "context_length"
    }
}

public struct OllamaShowRequest: Codable, Sendable {
    public let model: String
}

public struct OllamaShowResponse: Codable, Sendable {
    public let modelfile: String?
    public let parameters: String?
    public let template: String?
    public let details: OllamaModelDetails?
    public let capabilities: [String]?
    public let modelInfo: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case modelfile, parameters, template, details, capabilities
        case modelInfo = "model_info"
    }

    public var discoveredContextLength: Int? {
        guard let modelInfo else { return nil }
        for (key, value) in modelInfo where key.hasSuffix(".context_length") {
            if case .int(let ctx) = value { return ctx }
            if case .double(let ctx) = value { return Int(ctx) }
        }
        return nil
    }
}

public struct OllamaPullRequest: Codable, Sendable {
    public let model: String
    public let name: String
    public let stream: Bool

    public init(name: String, stream: Bool = true) {
        self.model = name
        self.name = name
        self.stream = stream
    }
}

public struct OllamaPullChunk: Codable, Sendable {
    public let status: String?
    public let digest: String?
    public let total: Int64?
    public let completed: Int64?
    public let error: String?
}

public struct OllamaDeleteRequest: Codable, Sendable {
    public let model: String
    public let name: String

    public init(name: String) {
        self.model = name
        self.name = name
    }
}

public struct OllamaKeepAliveRequest: Codable, Sendable {
    public let model: String
    public let keepAlive: OllamaKeepAliveValue

    enum CodingKeys: String, CodingKey {
        case model
        case keepAlive = "keep_alive"
    }
}

public enum OllamaKeepAliveValue: Codable, Sendable {
    case string(String)
    case number(Int)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let str): try container.encode(str)
        case .number(let num): try container.encode(num)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let num = try? container.decode(Int.self) {
            self = .number(num)
        } else {
            self = .string(try container.decode(String.self))
        }
    }
}

public enum OllamaThinkValue: Codable, Sendable {
    case bool(Bool)
    case string(String)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try container.encode(b)
        case .string(let s): try container.encode(s)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else {
            self = .string(try container.decode(String.self))
        }
    }
}

public struct OllamaChatRequest: Codable, Sendable {
    public let model: String
    public let messages: [OllamaChatMessage]
    public let stream: Bool
    public let keepAlive: String?
    public let think: OllamaThinkValue?
    public let options: OllamaChatOptions?

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, think, options
        case keepAlive = "keep_alive"
    }
}

public struct OllamaChatMessage: Codable, Sendable {
    public let role: String
    public let content: String
    public let thinking: String?
    public let images: [String]?

    public init(role: String, content: String, thinking: String? = nil, images: [String]? = nil) {
        self.role = role
        self.content = content
        self.thinking = thinking
        self.images = images
    }
}

public struct OllamaEmbedRequest: Codable, Sendable {
    public let model: String
    public let input: [String]
}

public struct OllamaEmbedResponse: Codable, Sendable {
    public let model: String?
    public let embeddings: [[Double]]
}

public struct OllamaChatOptions: Codable, Sendable {
    public var temperature: Double?
    public var topP: Double?
    public var topK: Int?
    public var numPredict: Int?
    public var numCtx: Int?
    public var seed: Int?
    public var repeatPenalty: Double?

    enum CodingKeys: String, CodingKey {
        case temperature, seed
        case topP = "top_p"
        case topK = "top_k"
        case numPredict = "num_predict"
        case numCtx = "num_ctx"
        case repeatPenalty = "repeat_penalty"
    }
}

public struct OllamaChatStreamChunk: Codable, Sendable {
    public let model: String?
    public let createdAt: String?
    public let message: OllamaChatMessage?
    public let done: Bool?
    public let doneReason: String?
    public let totalDuration: Int64?
    public let loadDuration: Int64?
    public let promptEvalCount: Int?
    public let promptEvalDuration: Int64?
    public let evalCount: Int?
    public let evalDuration: Int64?
    public let error: String?

    enum CodingKeys: String, CodingKey {
        case model, message, done, error
        case createdAt = "created_at"
        case doneReason = "done_reason"
        case totalDuration = "total_duration"
        case loadDuration = "load_duration"
        case promptEvalCount = "prompt_eval_count"
        case promptEvalDuration = "prompt_eval_duration"
        case evalCount = "eval_count"
        case evalDuration = "eval_duration"
    }
}

/// Lightweight Sendable heterogeneous JSON value for Ollama `model_info`.
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }
}
