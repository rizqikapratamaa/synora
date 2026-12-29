import Foundation

/// Redacts API keys, bearer tokens, and sensitive header values before logging or export.
public enum SecretRedactor {
    private static let patterns: [(regex: NSRegularExpression, replacement: String)] = {
        let specs: [(String, String)] = [
            (#"(?i)(authorization\s*[:=]\s*bearer\s+)[^\s,;"'\]]+"#, "$1[REDACTED]"),
            (#"(?i)(x-api-key\s*[:=]\s*)[^\s,;"'\]]+"#, "$1[REDACTED]"),
            (#"(?i)(x-goog-api-key\s*[:=]\s*)[^\s,;"'\]]+"#, "$1[REDACTED]"),
            (#"(?i)(api[_-]?key\s*[:=]\s*)[^\s,&;"'\]]+"#, "$1[REDACTED]"),
            (#"\bsk-(?:proj-|ant-|or-v1-)?[A-Za-z0-9_\-]{12,}\b"#, "[REDACTED_KEY]"),
            (#"\bAIza[0-9A-Za-z\-_]{20,}\b"#, "[REDACTED_KEY]"),
            (#"(?i)(bearer\s+)[A-Za-z0-9._\-]{16,}"#, "$1[REDACTED]")
        ]
        return specs.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, replacement)
        }
    }()

    public static func redact(_ input: String) -> String {
        var output = input
        for (regex, replacement) in patterns {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: replacement)
        }
        return output
    }
}

/// Bounded in-memory structured log store with automatic secret redaction.
/// Never writes diagnostic logs to disk automatically or transmits them externally.
public actor LogStore {
    public let capacity: Int
    private var buffer: [LogEntry] = []

    public init(capacity: Int = 500) {
        self.capacity = max(50, capacity)
    }

    public func log(_ level: LogLevel, category: LogCategory, _ message: String) {
        let sanitized = SecretRedactor.redact(message)
        let entry = LogEntry(level: level, category: category, message: sanitized)
        buffer.append(entry)
        if buffer.count > capacity {
            buffer.removeFirst(buffer.count - capacity)
        }
    }

    public func entries(
        minLevel: LogLevel = .debug,
        category: LogCategory? = nil,
        searchQuery: String = ""
    ) -> [LogEntry] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return buffer.filter { entry in
            guard entry.level >= minLevel else { return false }
            if let category, entry.category != category { return false }
            if !trimmed.isEmpty {
                return entry.message.lowercased().contains(trimmed)
                    || entry.category.rawValue.lowercased().contains(trimmed)
            }
            return true
        }
    }

    public func clear() {
        buffer.removeAll(keepingCapacity: true)
    }

    public func exportRedactedText() -> String {
        let formatter = ISO8601DateFormatter()
        return buffer.map { entry in
            "[\(formatter.string(from: entry.timestamp))] [\(entry.level.label)] [\(entry.category.rawValue)] \(SecretRedactor.redact(entry.message))"
        }.joined(separator: "\n")
    }
}
