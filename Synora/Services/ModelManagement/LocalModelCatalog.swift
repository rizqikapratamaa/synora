import Foundation

public enum LocalCatalogCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all = "All"
    case general = "General"
    case vision = "Vision"
    case coding = "Coding"
    case reasoning = "Reasoning"
    case lightweight = "Lightweight"

    public var id: String { rawValue }
}

public enum HardwareMemoryFit: Equatable, Sendable {
    case comfortable(label: String)
    case tight(label: String)
    case exceedsMemory(label: String)

    public var label: String {
        switch self {
        case .comfortable(let s), .tight(let s), .exceedsMemory(let s): s
        }
    }
}

/// Curated reference entry for an official Ollama library model tag.
/// Sizes and memory requirements are explicitly labeled as estimates.
public struct LocalCatalogEntry: Hashable, Sendable, Identifiable {
    public var id: String { tag }
    public let tag: String
    public let displayName: String
    public let family: String
    public let parameterSize: String
    public let quantization: String
    public let category: LocalCatalogCategory
    public let summary: String
    /// Approximate download size in bytes (reference estimate, may vary as tags update).
    public let approxDownloadBytes: Int64
    /// Estimated unified memory footprint when loaded with a conservative context window.
    public let estimatedMemoryBytes: Int64
    public let defaultContextLength: Int
    public let supportsVision: Bool
    public let supportsReasoning: Bool
    public let supportsToolCalling: Bool

    public init(
        tag: String,
        displayName: String,
        family: String,
        parameterSize: String,
        quantization: String,
        category: LocalCatalogCategory,
        summary: String,
        approxDownloadBytes: Int64,
        estimatedMemoryBytes: Int64,
        defaultContextLength: Int,
        supportsVision: Bool = false,
        supportsReasoning: Bool = false,
        supportsToolCalling: Bool = true
    ) {
        self.tag = tag
        self.displayName = displayName
        self.family = family
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.category = category
        self.summary = summary
        self.approxDownloadBytes = approxDownloadBytes
        self.estimatedMemoryBytes = estimatedMemoryBytes
        self.defaultContextLength = defaultContextLength
        self.supportsVision = supportsVision
        self.supportsReasoning = supportsReasoning
        self.supportsToolCalling = supportsToolCalling
    }

    /// Dynamically assesses unified memory fit against the host Mac's actual physical memory.
    public func hardwareFit(totalUnifiedMemoryBytes: UInt64) -> HardwareMemoryFit {
        let totalGB = max(1, Int(round(Double(totalUnifiedMemoryBytes) / 1_073_741_824.0)))
        let estRatio = Double(estimatedMemoryBytes) / Double(max(1, totalUnifiedMemoryBytes))
        if estRatio <= 0.50 {
            return .comfortable(label: "Fits \(totalGB) GB")
        } else if estRatio <= 0.75 {
            return .tight(label: "Tight on \(totalGB) GB")
        } else {
            return .exceedsMemory(label: "Heavy for \(totalGB) GB")
        }
    }
}

/// Curated reference catalog of official Ollama library models for one-click install, update, and uninstall.
public enum LocalModelCatalog {
    private static let gb: Int64 = 1_000_000_000

    public static let curatedModels: [LocalCatalogEntry] = [
        LocalCatalogEntry(
            tag: "llama3.2:3b",
            displayName: "Llama 3.2 3B",
            family: "llama",
            parameterSize: "3.2B",
            quantization: "Q4_K_M",
            category: .lightweight,
            summary: "Fast, compact general assistant suited for quick local responses and low memory usage.",
            approxDownloadBytes: Int64(2.0 * Double(gb)),
            estimatedMemoryBytes: Int64(2.8 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "gemma3:4b",
            displayName: "Gemma 3 4B",
            family: "gemma3",
            parameterSize: "4B",
            quantization: "Q4_K_M",
            category: .lightweight,
            summary: "Lightweight Google Gemma 3 model offering strong general quality on Apple Silicon laptops.",
            approxDownloadBytes: Int64(3.3 * Double(gb)),
            estimatedMemoryBytes: Int64(4.2 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "phi4-mini:3.8b",
            displayName: "Phi-4 Mini 3.8B",
            family: "phi3",
            parameterSize: "3.8B",
            quantization: "Q4_K_M",
            category: .lightweight,
            summary: "Compact instruction and logic model designed for memory-constrained local workflows.",
            approxDownloadBytes: Int64(2.5 * Double(gb)),
            estimatedMemoryBytes: Int64(3.4 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "qwen2.5:7b",
            displayName: "Qwen 2.5 7B",
            family: "qwen2",
            parameterSize: "7.6B",
            quantization: "Q4_K_M",
            category: .general,
            summary: "Balanced everyday local assistant with strong instruction following and structured output.",
            approxDownloadBytes: Int64(4.7 * Double(gb)),
            estimatedMemoryBytes: Int64(6.0 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "qwen3:8b",
            displayName: "Qwen 3 8B",
            family: "qwen3",
            parameterSize: "8.2B",
            quantization: "Q4_K_M",
            category: .reasoning,
            summary: "Hybrid thinking/non-thinking model supporting Ollama's native `think` reasoning traces.",
            approxDownloadBytes: Int64(5.2 * Double(gb)),
            estimatedMemoryBytes: Int64(6.8 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: true,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "deepseek-r1:8b",
            displayName: "DeepSeek-R1 8B",
            family: "qwen3",
            parameterSize: "8B",
            quantization: "Q4_K_M",
            category: .reasoning,
            summary: "Distilled step-by-step reasoning model exposing expandable reasoning traces in Synora.",
            approxDownloadBytes: Int64(5.2 * Double(gb)),
            estimatedMemoryBytes: Int64(6.8 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: true,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "qwen2.5-coder:7b",
            displayName: "Qwen 2.5 Coder 7B",
            family: "qwen2",
            parameterSize: "7.6B",
            quantization: "Q4_K_M",
            category: .coding,
            summary: "Code-specialized local model tuned for Swift, Python, TypeScript, debugging, and refactoring.",
            approxDownloadBytes: Int64(4.7 * Double(gb)),
            estimatedMemoryBytes: Int64(6.0 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "mistral:7b",
            displayName: "Mistral 7B",
            family: "llama",
            parameterSize: "7.2B",
            quantization: "Q4_0",
            category: .general,
            summary: "Classic 7B general-purpose model with fast token throughput on Apple Silicon.",
            approxDownloadBytes: Int64(4.1 * Double(gb)),
            estimatedMemoryBytes: Int64(5.4 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "gemma3:12b",
            displayName: "Gemma 3 12B",
            family: "gemma3",
            parameterSize: "12B",
            quantization: "Q4_K_M",
            category: .general,
            summary: "Higher-capability mid-size model; best used with conservative 4096 context on 16 GB Macs.",
            approxDownloadBytes: Int64(8.1 * Double(gb)),
            estimatedMemoryBytes: Int64(10.0 * Double(gb)),
            defaultContextLength: 4096,
            supportsReasoning: false,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "qwen2.5-coder:14b",
            displayName: "Qwen 2.5 Coder 14B",
            family: "qwen2",
            parameterSize: "14.8B",
            quantization: "Q4_K_M",
            category: .coding,
            summary: "Stronger 14B coding model suited to 24 GB+ Macs or single-model 16 GB sessions.",
            approxDownloadBytes: Int64(9.0 * Double(gb)),
            estimatedMemoryBytes: Int64(11.2 * Double(gb)),
            defaultContextLength: 4096,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "deepseek-r1:14b",
            displayName: "DeepSeek-R1 14B",
            family: "qwen2",
            parameterSize: "14.8B",
            quantization: "Q4_K_M",
            category: .reasoning,
            summary: "Deeper local reasoning model recommended for 24 GB+ Macs or tight single-model 16 GB use.",
            approxDownloadBytes: Int64(9.0 * Double(gb)),
            estimatedMemoryBytes: Int64(11.4 * Double(gb)),
            defaultContextLength: 4096,
            supportsReasoning: true,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "qwen3-vl:2b",
            displayName: "Qwen3-VL 2B",
            family: "qwen3-vl",
            parameterSize: "2B",
            quantization: "Q4_K_M",
            category: .vision,
            summary: "Ultra-lightweight local vision-language model for screenshots, UI layouts, and fast image Q&A.",
            approxDownloadBytes: Int64(1.9 * Double(gb)),
            estimatedMemoryBytes: Int64(2.8 * Double(gb)),
            defaultContextLength: 8192,
            supportsVision: true,
            supportsReasoning: false,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "qwen3-vl:4b",
            displayName: "Qwen3-VL 4B",
            family: "qwen3-vl",
            parameterSize: "4B",
            quantization: "Q4_K_M",
            category: .vision,
            summary: "Balanced Apple Silicon vision-language model ideal for 16 GB Macs analyzing screenshots & documents.",
            approxDownloadBytes: Int64(3.3 * Double(gb)),
            estimatedMemoryBytes: Int64(4.6 * Double(gb)),
            defaultContextLength: 8192,
            supportsVision: true,
            supportsReasoning: true,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "qwen3-vl:8b",
            displayName: "Qwen3-VL 8B",
            family: "qwen3-vl",
            parameterSize: "8B",
            quantization: "Q4_K_M",
            category: .vision,
            summary: "High-accuracy local vision-language model for complex diagrams, error screenshots, and OCR reasoning.",
            approxDownloadBytes: Int64(6.1 * Double(gb)),
            estimatedMemoryBytes: Int64(7.8 * Double(gb)),
            defaultContextLength: 8192,
            supportsVision: true,
            supportsReasoning: true,
            supportsToolCalling: true
        ),
        LocalCatalogEntry(
            tag: "qwen2.5vl:7b",
            displayName: "Qwen 2.5 VL 7B",
            family: "qwen2.5vl",
            parameterSize: "7B",
            quantization: "Q4_K_M",
            category: .vision,
            summary: "Proven local vision-language model with strong document, chart, and screenshot comprehension.",
            approxDownloadBytes: Int64(6.0 * Double(gb)),
            estimatedMemoryBytes: Int64(7.6 * Double(gb)),
            defaultContextLength: 8192,
            supportsVision: true,
            supportsReasoning: false,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "minicpm-v:8b",
            displayName: "MiniCPM-V 8B",
            family: "minicpm-v",
            parameterSize: "8B",
            quantization: "Q4_K_M",
            category: .vision,
            summary: "Compact vision-language model tailored for edge & laptop image understanding.",
            approxDownloadBytes: Int64(5.5 * Double(gb)),
            estimatedMemoryBytes: Int64(7.0 * Double(gb)),
            defaultContextLength: 4096,
            supportsVision: true,
            supportsReasoning: false,
            supportsToolCalling: false
        ),
        LocalCatalogEntry(
            tag: "qwen3:32b",
            displayName: "Qwen 3 32B",
            family: "qwen3",
            parameterSize: "32.8B",
            quantization: "Q4_K_M",
            category: .reasoning,
            summary: "High-capacity reasoning & coding model recommended for 36 GB+ unified memory Apple Silicon Macs.",
            approxDownloadBytes: Int64(20.0 * Double(gb)),
            estimatedMemoryBytes: Int64(24.0 * Double(gb)),
            defaultContextLength: 8192,
            supportsReasoning: true,
            supportsToolCalling: true
        )
    ]

    public static func filter(
        category: LocalCatalogCategory,
        searchQuery: String
    ) -> [LocalCatalogEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return curatedModels.filter { entry in
            if category != .all && entry.category != category {
                return false
            }
            if !q.isEmpty {
                return entry.displayName.lowercased().contains(q)
                    || entry.tag.lowercased().contains(q)
                    || entry.family.lowercased().contains(q)
                    || entry.summary.lowercased().contains(q)
            }
            return true
        }
    }

    /// Matches an installed Ollama model descriptor to a catalog tag (handling `:latest` variants cleanly).
    public static func matchingInstalledModel(
        for entry: LocalCatalogEntry,
        in installedLocalModels: [ModelDescriptor]
    ) -> ModelDescriptor? {
        let normalizedTag = entry.tag.lowercased()
        return installedLocalModels.first { model in
            let name = model.id.modelName.lowercased()
            return name == normalizedTag
                || (!normalizedTag.contains(":") && name == "\(normalizedTag):latest")
        }
    }
}
