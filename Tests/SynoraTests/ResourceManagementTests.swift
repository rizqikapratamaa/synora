import Foundation
import Testing
@testable import SynoraCore

@Suite("Resource Monitoring & Policies")
struct ResourceManagementTests {
    private func makeSnapshot(pressure: MemoryPressureLevel, usedGB: UInt64, totalGB: UInt64 = 16) -> SystemResourceSnapshot {
        let gb: UInt64 = 1024 * 1024 * 1024
        return SystemResourceSnapshot(
            totalMemoryBytes: totalGB * gb,
            usedMemoryBytes: usedGB * gb,
            availableMemoryEstimateBytes: (totalGB - usedGB) * gb,
            activeMemoryBytes: (usedGB / 2) * gb,
            wiredMemoryBytes: 2 * gb,
            compressedMemoryBytes: 1 * gb,
            swapUsedBytes: 512 * 1024 * 1024,
            swapTotalBytes: 2 * gb,
            memoryPressure: pressure,
            cpuUtilizationPercent: 25.0,
            availableDiskBytes: 200 * Int64(gb),
            totalDiskBytes: 500 * Int64(gb)
        )
    }

    @Test("Live SystemResourceMonitor discovers host hardware and samples bounded history without private APIs")
    func liveHostResourceSampling() async {
        let monitor = SystemResourceMonitor(historyCapacity: 25)
        let profile = monitor.discoverHardwareProfile()
        #expect(profile.totalUnifiedMemoryBytes > 0)
        #expect(profile.logicalCPUCount > 0)
        #expect(!profile.architecture.isEmpty)

        let snap = await monitor.sampleNow()
        #expect(snap.totalMemoryBytes == profile.totalUnifiedMemoryBytes)
        #expect(snap.usedMemoryBytes <= snap.totalMemoryBytes)
        #expect(snap.gpuUtilizationPercent == nil) // Never fabricated
        #expect((await monitor.recentHistory()).count == 1)
    }

    @Test("Auto-unload is opt-in only, requires hysteresis, respects cooldown, and protects active inference")
    func policyHysteresisCooldownAndProtection() {
        var engine = ResourcePolicyEngine()
        var policy = ResourcePolicyConfig.conservative16GB
        let loaded = [
            LoadedModelInfo(name: "active-model:7b", model: "active-model:7b", sizeBytes: 5_000_000_000, sizeVRAMBytes: 5_000_000_000),
            LoadedModelInfo(name: "idle-model:3b", model: "idle-model:3b", sizeBytes: 2_000_000_000, sizeVRAMBytes: 2_000_000_000)
        ]
        let highSnap = makeSnapshot(pressure: .critical, usedGB: 15)
        let t0 = Date()

        // By default, auto-unload is OFF -> only warns
        let defaultAction = engine.evaluate(snapshot: highSnap, policy: policy, loadedModels: loaded, activeInferenceModels: ["active-model:7b"], now: t0)
        if case .warnHighMemoryPressure = defaultAction {} else { Issue.record("Expected warning only when auto-unload disabled") }

        // Enable opt-in auto-unload with 3-sample hysteresis
        policy.autoUnloadIdleOnSustainedPressure = true
        policy.sustainedPressureSampleCount = 3
        policy.unloadCooldownSeconds = 120
        engine = ResourcePolicyEngine()

        // Samples 1 and 2 only warn (hysteresis prevents thrashing)
        _ = engine.evaluate(snapshot: highSnap, policy: policy, loadedModels: loaded, activeInferenceModels: ["active-model:7b"], now: t0)
        let second = engine.evaluate(snapshot: highSnap, policy: policy, loadedModels: loaded, activeInferenceModels: ["active-model:7b"], now: t0.addingTimeInterval(5))
        if case .warnHighMemoryPressure = second {} else { Issue.record("Expected warning before hysteresis threshold") }

        // Sample 3 triggers unload ONLY for idle-model:3b (active-model:7b is protected!)
        let third = engine.evaluate(snapshot: highSnap, policy: policy, loadedModels: loaded, activeInferenceModels: ["active-model:7b"], now: t0.addingTimeInterval(10))
        if case .unloadIdleModels(let names, _) = third {
            #expect(names == ["idle-model:3b"])
        } else {
            Issue.record("Expected idle model unload on 3rd consecutive high-pressure sample")
        }

        // Subsequent pressure during cooldown must NOT unload again
        for offset in [20.0, 25.0, 30.0] {
            let duringCooldown = engine.evaluate(snapshot: highSnap, policy: policy, loadedModels: loaded, activeInferenceModels: [], now: t0.addingTimeInterval(offset))
            if case .unloadIdleModels = duringCooldown {
                Issue.record("Should not unload during cooldown window")
            }
        }
    }
}
