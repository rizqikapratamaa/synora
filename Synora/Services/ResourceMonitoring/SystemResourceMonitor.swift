import Darwin
import Foundation

/// Lightweight native macOS resource monitor using ONLY public, unprivileged APIs:
/// `host_statistics64`, `HOST_CPU_LOAD_INFO`, `sysctl`, `FileManager`, and `libproc` (ADR-0006).
public actor SystemResourceMonitor {
    public let historyCapacity: Int
    private var history: [SystemResourceSnapshot] = []
    private var previousCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?

    public init(historyCapacity: Int = 120) {
        self.historyCapacity = max(20, historyCapacity)
    }

    /// Dynamically discovers host hardware without hardcoding machine assumptions (Section 5).
    public nonisolated func discoverHardwareProfile() -> HardwareProfile {
        var arch = "unknown"
        var uts = utsname()
        if uname(&uts) == 0 {
            arch = withUnsafePointer(to: &uts.machine) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                    String(cString: $0)
                }
            }
        }

        let cpuBrand = Self.sysctlString("machdep.cpu.brand_string") ?? arch
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let cpuCount = ProcessInfo.processInfo.processorCount
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "macOS \(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"
        let disk = Self.diskSpace()

        return HardwareProfile(
            architecture: arch,
            isAppleSilicon: arch == "arm64",
            cpuBrand: cpuBrand,
            logicalCPUCount: cpuCount,
            totalUnifiedMemoryBytes: memBytes,
            macOSVersion: osString,
            totalDiskBytes: disk.total
        )
    }

    public func latestSnapshot() -> SystemResourceSnapshot? {
        history.last
    }

    public func recentHistory() -> [SystemResourceSnapshot] {
        history
    }

    /// Captures one resource sample and appends it to the bounded historical ring buffer.
    public func sampleNow() -> SystemResourceSnapshot {
        let totalMem = ProcessInfo.processInfo.physicalMemory
        let mem = Self.sampleUnifiedMemory(totalBytes: totalMem)
        let swap = Self.sampleSwapUsage()
        let pressure = Self.sampleMemoryPressure()
        let cpuPct = sampleCPUPercent()
        let disk = Self.diskSpace()
        let procs = Self.sampleRelevantProcesses()

        let snapshot = SystemResourceSnapshot(
            timestamp: Date(),
            totalMemoryBytes: totalMem,
            usedMemoryBytes: mem.used,
            availableMemoryEstimateBytes: mem.availableEstimate,
            activeMemoryBytes: mem.active,
            wiredMemoryBytes: mem.wired,
            compressedMemoryBytes: mem.compressed,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            memoryPressure: pressure,
            cpuUtilizationPercent: cpuPct,
            gpuUtilizationPercent: nil,
            gpuStatusNote: "Unavailable via unprivileged public macOS APIs",
            availableDiskBytes: disk.available,
            totalDiskBytes: disk.total,
            processes: procs
        )

        history.append(snapshot)
        if history.count > historyCapacity {
            history.removeFirst(history.count - historyCapacity)
        }
        return snapshot
    }

    // MARK: - Public Mach / sysctl / libproc Samplers

    private static func sampleUnifiedMemory(
        totalBytes: UInt64
    ) -> (used: UInt64, availableEstimate: UInt64, active: UInt64, wired: UInt64, compressed: UInt64) {
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize > 0 ? pageSize : 16384)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else {
            return (0, totalBytes, 0, 0, 0)
        }

        let active = UInt64(stats.active_count) * ps
        let wired = UInt64(stats.wire_count) * ps
        let compressed = UInt64(stats.compressor_page_count) * ps
        let internalApp = UInt64(stats.internal_page_count) * ps
        let purgeable = UInt64(stats.purgeable_count) * ps
        // Aligns with Activity Monitor's Memory Used ≈ App Memory (internal - purgeable) + Wired + Compressed
        let appMem = internalApp > purgeable ? (internalApp - purgeable) : internalApp
        let used = min(totalBytes, appMem + wired + compressed)
        let available = totalBytes > used ? (totalBytes - used) : 0
        return (used, available, active, wired, compressed)
    }

    private static func sampleSwapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let res = sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        guard res == 0 else { return (0, 0) }
        return (swap.xsu_used, swap.xsu_total)
    }

    private static func sampleMemoryPressure() -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let res = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        guard res == 0 else { return .unknown }
        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return level <= 1 ? .normal : .warning
        }
    }

    private func sampleCPUPercent() -> Double? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let current = (
            user: UInt64(load.cpu_ticks.0),
            system: UInt64(load.cpu_ticks.1),
            idle: UInt64(load.cpu_ticks.2),
            nice: UInt64(load.cpu_ticks.3)
        )
        defer { previousCPUTicks = current }

        guard let prev = previousCPUTicks else { return nil }
        let dUser = current.user >= prev.user ? current.user - prev.user : 0
        let dSys = current.system >= prev.system ? current.system - prev.system : 0
        let dIdle = current.idle >= prev.idle ? current.idle - prev.idle : 0
        let dNice = current.nice >= prev.nice ? current.nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return 0 }
        return min(100.0, max(0.0, Double(dUser + dSys + dNice) / Double(total) * 100.0))
    }

    private static func diskSpace() -> (available: Int64?, total: Int64?) {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? homeURL.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]) else {
            return (nil, nil)
        }
        let avail = values.volumeAvailableCapacityForImportantUsage ?? values.volumeAvailableCapacity.map { Int64($0) }
        let total = values.volumeTotalCapacity.map { Int64($0) }
        return (avail, total)
    }

    private static func sampleRelevantProcesses() -> [ProcessResourceInfo] {
        var results: [ProcessResourceInfo] = []
        let myPID = getpid()

        let bufferCount = proc_listallpids(nil, 0)
        guard bufferCount > 0 else { return results }
        var pids = [pid_t](repeating: 0, count: Int(bufferCount) + 64)
        let actualBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let pidCount = Int(actualBytes) / MemoryLayout<pid_t>.size

        var pathBuffer = [CChar](repeating: 0, count: 4096) // MAXPATHLEN * 4

        for i in 0..<max(0, pidCount) {
            let pid = pids[i]
            guard pid > 0 else { continue }

            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let execPath = pathLen > 0 ? Self.decodeCString(pathBuffer) : nil
            let baseName = execPath.map { ($0 as NSString).lastPathComponent } ?? ""
            let lowerName = baseName.lowercased()

            let role: ProcessResourceInfo.ProcessRole?
            if pid == myPID {
                role = .synoraApp
            } else if lowerName.contains("ollama") && lowerName.contains("runner") {
                role = .modelRunner
            } else if lowerName == "ollama" || lowerName == "ollama-darwin" {
                role = .runtimeServer
            } else {
                role = nil
            }

            guard let matchedRole = role else { continue }

            var taskInfo = proc_taskinfo()
            let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
            let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskSize)
            if got == taskSize {
                let cpuSeconds = Double(taskInfo.pti_total_user + taskInfo.pti_total_system) / 1_000_000_000.0
                results.append(ProcessResourceInfo(
                    pid: pid,
                    name: baseName.isEmpty ? "PID \(pid)" : baseName,
                    role: matchedRole,
                    residentMemoryBytes: taskInfo.pti_resident_size,
                    cpuSecondsTotal: cpuSeconds,
                    executablePath: execPath
                ))
            }
        }
        return results.sorted { $0.residentMemoryBytes > $1.residentMemoryBytes }
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return Self.decodeCString(buffer)
    }

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
