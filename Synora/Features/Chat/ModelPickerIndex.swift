import Foundation

struct ModelPickerSection: Identifiable, Equatable {
    let title: String
    let models: [ModelDescriptor]
    var id: String { title }
}

enum ModelLocationFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case local = "Local"
    case cloud = "Cloud"
    var id: String { rawValue }
}

/// Search and grouping for the model selector. Each model appears once, in the first group that fits.
enum ModelPickerIndex {
    static let recentLimit = 4

    static func sections(
        models: [ModelDescriptor],
        query: String = "",
        location: ModelLocationFilter = .all,
        reasoningOnly: Bool = false,
        localOnlyMode: Bool,
        favorites: Set<String> = [],
        recents: [String] = []
    ) -> [ModelPickerSection] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        var remaining = models.filter { model in
            if model.executionLocation == .cloud && (localOnlyMode || location == .local) { return false }
            if location == .cloud && model.executionLocation != .cloud { return false }
            if location == .local && model.executionLocation != .local { return false }
            if reasoningOnly && !model.capabilities.supportsReasoning { return false }
            let text = "\(model.displayName) \(model.providerName) \(model.family ?? "")".lowercased()
            return terms.allSatisfy { text.contains($0) }
        }

        func take(_ matches: (ModelDescriptor) -> Bool) -> [ModelDescriptor] {
            let taken = remaining.filter(matches)
            remaining.removeAll(where: matches)
            return taken
        }

        let favorite = take { favorites.contains($0.id.canonicalKey) }
        let recentKeys = terms.isEmpty ? Array(recents.prefix(recentLimit)) : []
        let recent = take { recentKeys.contains($0.id.canonicalKey) }
            .sorted { recentKeys.firstIndex(of: $0.id.canonicalKey)! < recentKeys.firstIndex(of: $1.id.canonicalKey)! }
        return [
            ModelPickerSection(title: "Favorites", models: favorite),
            ModelPickerSection(title: "Recent", models: recent),
            ModelPickerSection(title: "On this Mac", models: take { $0.executionLocation == .local }),
            ModelPickerSection(title: "Cloud", models: take { $0.executionLocation == .cloud }),
            ModelPickerSection(title: "Other", models: remaining)
        ].filter { !$0.models.isEmpty }
    }
}
