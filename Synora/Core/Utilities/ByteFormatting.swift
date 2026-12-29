import Foundation

public enum SynoraFormatter {
    public static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .memory)
    }

    public static func diskBytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    public static func bytes(_ count: UInt64) -> String {
        let clamped = count > UInt64(Int64.max) ? Int64.max : Int64(count)
        return ByteCountFormatter.string(fromByteCount: clamped, countStyle: .memory)
    }

    public static func duration(_ seconds: Double) -> String {
        if seconds < 1.0 {
            return String(format: "%.0f ms", seconds * 1000)
        } else if seconds < 60.0 {
            return String(format: "%.2f s", seconds)
        } else {
            let mins = Int(seconds) / 60
            let rem = seconds.truncatingRemainder(dividingBy: 60)
            return String(format: "%dm %.1fs", mins, rem)
        }
    }

    /// Position in a recording, such as 0:07, 2:31 or 1:02:03.
    public static func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds)) : 0
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    public static func tokensPerSecond(_ tps: Double) -> String {
        String(format: "%.1f tok/s", tps)
    }

    public static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    public static func usd(_ amount: Decimal) -> String {
        let number = NSDecimalNumber(decimal: amount)
        let doubleVal = number.doubleValue
        if doubleVal > 0 && doubleVal < 0.01 {
            return String(format: "$%.5f", doubleVal)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.locale = Locale(identifier: "en_US")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        return formatter.string(from: number) ?? "$\(number)"
    }
}
