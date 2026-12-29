import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct LogsView: View {
    @Bindable var container: AppContainer
    @State private var searchQuery = ""
    @State private var selectedCategory: LogCategory? = nil
    @State private var minLevel: LogLevel = .debug

    public init(container: AppContainer) {
        self.container = container
    }

    private var filteredLogs: [LogEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return container.logs.reversed().filter { entry in
            guard entry.level >= minLevel else { return false }
            if let cat = selectedCategory, entry.category != cat { return false }
            if !q.isEmpty {
                return entry.message.lowercased().contains(q)
                    || entry.category.rawValue.lowercased().contains(q)
            }
            return true
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                SectionHeader(
                    "Logs",
                    subtitle: "Bounded in-memory ring buffer (max 500 entries). Secrets and API keys are automatically redacted."
                ) {
                    HStack(spacing: SynoraTokens.Spacing.sm) {
                        Button("Refresh") {
                            Task { await container.refreshLogs() }
                        }
                        .buttonStyle(SynoraSecondaryButtonStyle())

                        Button("Export Redacted…") { exportLogs() }
                            .buttonStyle(SynoraSecondaryButtonStyle())

                        Button("Clear") {
                            Task {
                                await container.logStore.clear()
                                await container.refreshLogs()
                            }
                        }
                        .buttonStyle(SynoraDestructiveButtonStyle())
                    }
                }

                HStack(spacing: SynoraTokens.Spacing.sm) {
                    TextField("Search logs…", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)

                    Picker("Level", selection: $minLevel) {
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            Text(level.label).tag(level)
                        }
                    }
                    .frame(width: 140)

                    Picker("Category", selection: $selectedCategory) {
                        Text("All Categories").tag(Optional<LogCategory>.none)
                        ForEach(LogCategory.allCases) { cat in
                            Text(cat.rawValue).tag(Optional(cat))
                        }
                    }
                    .frame(width: 160)

                    Spacer()
                    Text("\(filteredLogs.count) entries")
                        .font(SynoraTokens.Typography.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(SynoraTokens.Spacing.lg)

            Divider()

            if filteredLogs.isEmpty {
                EmptyStateView(
                    symbol: "doc.text.magnifyingglass",
                    title: "No Matching Logs",
                    message: "Operational events from runtime management, inference, and security checks appear here."
                )
            } else {
                List(filteredLogs) { entry in
                    HStack(alignment: .top, spacing: SynoraTokens.Spacing.sm) {
                        Text(entry.timestamp, style: .time)
                            .font(SynoraTokens.Typography.micro.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 65, alignment: .leading)
                        StatusBadge(entry.level.label, tone: tone(for: entry.level))
                        CapabilityBadge(entry.category.rawValue)
                        Text(entry.message)
                            .font(SynoraTokens.Typography.code)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func tone(for level: LogLevel) -> StatusTone {
        switch level {
        case .debug: .neutral
        case .info: .info
        case .warning: .warning
        case .error: .critical
        }
    }

    private func exportLogs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "synora-logs-redacted.log"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                let text = await container.logStore.exportRedactedText()
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
