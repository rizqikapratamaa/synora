import Foundation

public enum LogLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case debug
    case info
    case warning
    case error

    public var label: String { rawValue.uppercased() }

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum LogCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case app = "App"
    case runtime = "Runtime"
    case inference = "Inference"
    case models = "Models"
    case resources = "Resources"
    case security = "Security"
    case persistence = "Persistence"

    public var id: String { rawValue }
}

public struct LogEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let category: LogCategory
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        category: LogCategory,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }
}
