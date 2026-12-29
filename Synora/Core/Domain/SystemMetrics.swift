import Foundation

/// Dynamically discovered host hardware profile (never hardcoded to one Mac).
public struct HardwareProfile: Hashable, Sendable {
    public let architecture: String
    public let isAppleSilicon: Bool
    public let cpuBrand: String
    public let logicalCPUCount: Int
    public let totalUnifiedMemoryBytes: UInt64
    public let macOSVersion: String
    public let totalDiskBytes: Int64?

    public init(
        architecture: String,
        isAppleSilicon: Bool,
        cpuBrand: String,
        logicalCPUCount: Int,
        totalUnifiedMemoryBytes: UInt64,
        macOSVersion: String,
        totalDiskBytes: Int64?
    ) {
        self.architecture = architecture
        self.isAppleSilicon = isAppleSilicon
        self.cpuBrand = cpuBrand
        self.logicalCPUCount = logicalCPUCount
        self.totalUnifiedMemoryBytes = totalUnifiedMemoryBytes
        self.macOSVersion = macOSVersion
        self.totalDiskBytes = totalDiskBytes
    }
}

public enum MemoryPressureLevel: String, Codable, Hashable, Sendable {
    case normal
    case warning
    case critical
    case unknown

    public var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Elevated"
        case .critical: "Critical"
        case .unknown: "Unavailable"
        }
    }
}

/// Process-level snapshot for Synora, Ollama server, and Ollama runner subprocesses.
public struct ProcessResourceInfo: Hashable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let role: ProcessRole
    public let residentMemoryBytes: UInt64
    public let cpuSecondsTotal: Double
    public let executablePath: String?

    public enum ProcessRole: String, Hashable, Sendable {
        case synoraApp = "Synora App"
        case runtimeServer = "Runtime Server"
        case modelRunner = "Model Runner"
    }

    public init(
        pid: Int32,
        name: String,
        role: ProcessRole,
        residentMemoryBytes: UInt64,
        cpuSecondsTotal: Double,
        executablePath: String? = nil
    ) {
        self.pid = pid
        self.name = name
        self.role = role
        self.residentMemoryBytes = residentMemoryBytes
        self.cpuSecondsTotal = cpuSecondsTotal
        self.executablePath = executablePath
    }
}

/// Point-in-time macOS system snapshot with unified memory clarity and provenance (ADR-0006).
public struct SystemResourceSnapshot: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let totalMemoryBytes: UInt64
    public let usedMemoryBytes: UInt64
    public let availableMemoryEstimateBytes: UInt64
    public let activeMemoryBytes: UInt64
    public let wiredMemoryBytes: UInt64
    public let compressedMemoryBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let memoryPressure: MemoryPressureLevel
    /// Aggregate system CPU usage in [0, 100], measured via `HOST_CPU_LOAD_INFO` deltas.
    public let cpuUtilizationPercent: Double?
    /// GPU utilization is explicitly optional and marked unavailable unless a reliable unprivileged public API exists.
    public let gpuUtilizationPercent: Double?
    public let gpuStatusNote: String
    public let availableDiskBytes: Int64?
    public let totalDiskBytes: Int64?
    public let processes: [ProcessResourceInfo]

    public var memoryUtilizationFraction: Double {
        guard totalMemoryBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedMemoryBytes) / Double(totalMemoryBytes)))
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        totalMemoryBytes: UInt64,
        usedMemoryBytes: UInt64,
        availableMemoryEstimateBytes: UInt64,
        activeMemoryBytes: UInt64,
        wiredMemoryBytes: UInt64,
        compressedMemoryBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        memoryPressure: MemoryPressureLevel,
        cpuUtilizationPercent: Double?,
        gpuUtilizationPercent: Double? = nil,
        gpuStatusNote: String = "Unavailable without privileged/private telemetry APIs",
        availableDiskBytes: Int64?,
        totalDiskBytes: Int64?,
        processes: [ProcessResourceInfo] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.totalMemoryBytes = totalMemoryBytes
        self.usedMemoryBytes = usedMemoryBytes
        self.availableMemoryEstimateBytes = availableMemoryEstimateBytes
        self.activeMemoryBytes = activeMemoryBytes
        self.wiredMemoryBytes = wiredMemoryBytes
        self.compressedMemoryBytes = compressedMemoryBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.memoryPressure = memoryPressure
        self.cpuUtilizationPercent = cpuUtilizationPercent
        self.gpuUtilizationPercent = gpuUtilizationPercent
        self.gpuStatusNote = gpuStatusNote
        self.availableDiskBytes = availableDiskBytes
        self.totalDiskBytes = totalDiskBytes
        self.processes = processes
    }
}
