import AppKit
import SwiftUI

/// Native SwiftUI Markdown renderer supporting headings, lists, blockquotes, tables,
/// inline code, syntax-highlighted copyable fenced code blocks, and collapsible reasoning traces.
/// Security invariant: NEVER executes HTML, JavaScript, or shell commands from model output.
public struct MarkdownMessageView: View {
    let content: String

    public init(content: String) {
        self.content = content
    }

    public var body: some View {
        let blocks = MarkdownBlockParser.parse(content)
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownBlockView(block: block).equatable()
            }
        }
        .textSelection(.enabled)
    }
}

/// One block. Equatable, so while a reply streams only the block being written is rebuilt.
private struct MarkdownBlockView: View, Equatable {
    let block: MarkdownBlock

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.block == rhs.block }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            inlineMarkdownText(text)
                .font(headingFont(level))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, level == 1 ? SynoraTokens.Spacing.xs : SynoraTokens.Spacing.xxs)
        case .paragraph(let text):
            inlineMarkdownText(text)
                .font(SynoraTokens.Typography.reading)
                .lineSpacing(SynoraTokens.Spacing.xxxs)
                .fixedSize(horizontal: false, vertical: true)
        case .codeBlock(let language, let code):
            CodeBlockView(language: language, code: code)
        case .blockquote(let text):
            HStack(alignment: .top, spacing: SynoraTokens.Spacing.sm) {
                Capsule()
                    .fill(SynoraTokens.Colors.controlFill)
                    .frame(width: SynoraTokens.Spacing.xxs)
                inlineMarkdownText(text)
                    .font(SynoraTokens.Typography.reading)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, SynoraTokens.Spacing.xxxs)
        case .list(let items, let ordered):
            VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .firstTextBaseline, spacing: SynoraTokens.Spacing.xs) {
                        Text(ordered ? "\(idx + 1)." : "•")
                            .font(SynoraTokens.Typography.reading.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: SynoraTokens.Spacing.lg, alignment: .trailing)
                        inlineMarkdownText(item)
                            .font(SynoraTokens.Typography.reading)
                            .lineSpacing(SynoraTokens.Spacing.xxxs)
                    }
                }
            }
        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows)
        case .divider:
            Divider()
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title3.weight(.semibold)
        case 2: .headline
        default: .subheadline.weight(.semibold)
        }
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

public struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false

    public init(language: String, code: String) {
        self.language = language
        self.code = code
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "Code" : language.capitalized)
                    .font(SynoraTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(SynoraTokens.Typography.caption)
                        .synoraSymbolTransition()
                        .padding(.horizontal, SynoraTokens.Spacing.xs)
                        .frame(height: SynoraTokens.Size.compactButtonHeight)
                }
                .buttonStyle(SynoraGhostButtonStyle(radius: SynoraTokens.Radius.badge))
                .foregroundStyle(.secondary)
                .synoraAnimation(.quick, value: copied)
                .accessibilityLabel(copied ? "Code copied" : "Copy code block")
            }
            .padding(.leading, SynoraTokens.Spacing.md)
            .padding(.trailing, SynoraTokens.Spacing.xs)
            .padding(.top, SynoraTokens.Spacing.xs)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(SimpleSyntaxHighlighter.highlight(code, language: language))
                    .font(SynoraTokens.Typography.code)
                    .lineSpacing(SynoraTokens.Spacing.xxxs)
                    .padding(.horizontal, SynoraTokens.Spacing.md)
                    .padding(.top, SynoraTokens.Spacing.xs)
                    .padding(.bottom, SynoraTokens.Spacing.md)
                    .textSelection(.enabled)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: SynoraTokens.Radius.card, style: .continuous)
                .fill(SynoraTokens.Colors.subtleFill)
        )
    }
}

/// Expandable model-generated reasoning section (ADR-0012).
public struct ReasoningDisclosureView: View {
    let reasoning: String
    let isStreaming: Bool
    @State private var isExpanded = false

    public init(reasoning: String, isStreaming: Bool = false) {
        self.reasoning = reasoning
        self.isStreaming = isStreaming
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.xs) {
            Button {
                withSynoraAnimation {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: SynoraTokens.Spacing.xs) {
                    Image(systemName: "chevron.right")
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconMicro, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Image(systemName: "brain")
                        .font(SynoraTokens.Typography.icon(SynoraTokens.Size.iconSmall))
                    Text(isStreaming ? "Reasoning (streaming…)" : "Reasoning trace")
                        .font(SynoraTokens.Typography.caption.weight(.medium))
                    Spacer()
                    Text("Model-generated")
                        .font(SynoraTokens.Typography.micro)
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, SynoraTokens.Spacing.xxs)
                .padding(.horizontal, SynoraTokens.Spacing.xs)
            }
            .buttonStyle(SynoraGhostButtonStyle(radius: SynoraTokens.Radius.badge))
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                Text(reasoning)
                    .font(SynoraTokens.Typography.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(SynoraTokens.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: SynoraTokens.Radius.control)
                            .fill(SynoraTokens.Colors.subtleFill)
                    )
                    .synoraTransition(.fade)
            }
        }
    }
}

private struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(SynoraTokens.Typography.caption.weight(.semibold))
                            .padding(.horizontal, SynoraTokens.Spacing.md)
                            .padding(.vertical, SynoraTokens.Spacing.xs)
                            .frame(minWidth: 100, alignment: .leading)
                    }
                }
                .background(SynoraTokens.Colors.subtleFill)
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { colIdx in
                            let val = colIdx < row.count ? row[colIdx] : ""
                            Text(val)
                                .font(SynoraTokens.Typography.callout)
                                .padding(.horizontal, SynoraTokens.Spacing.md)
                                .padding(.vertical, SynoraTokens.Spacing.xs)
                                .frame(minWidth: 100, alignment: .leading)
                        }
                    }
                    if rowIdx < rows.count - 1 {
                        Divider()
                    }
                }
            }
            .background(SynoraTokens.Colors.subtleFill)
            .clipShape(RoundedRectangle(cornerRadius: SynoraTokens.Radius.control))
        }
    }
}

// MARK: - Pure Swift Block Parser & Lightweight Syntax Highlighter

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case codeBlock(language: String, code: String)
    case blockquote(String)
    case list(items: [String], ordered: Bool)
    case table(headers: [String], rows: [[String]])
    case divider
}

public enum MarkdownBlockParser {
    public static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                idx += 1
                var codeLines: [String] = []
                while idx < lines.count && !lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[idx])
                    idx += 1
                }
                if idx < lines.count { idx += 1 }
                blocks.append(.codeBlock(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                idx += 1
                continue
            }

            // Headings
            if let heading = heading(trimmed) {
                blocks.append(heading)
                idx += 1
                continue
            }

            // Markdown table (header + separator row)
            if trimmed.contains("|"), idx + 1 < lines.count, isTableSeparator(lines[idx + 1]) {
                let headers = splitTableRow(trimmed)
                idx += 2
                var rows: [[String]] = []
                while idx < lines.count {
                    let rowTrimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                    guard !rowTrimmed.isEmpty && rowTrimmed.contains("|") else { break }
                    rows.append(splitTableRow(rowTrimmed))
                    idx += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while idx < lines.count && lines[idx].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = lines[idx].trimmingCharacters(in: .whitespaces)
                    q.removeFirst()
                    quoteLines.append(q.trimmingCharacters(in: .whitespaces))
                    idx += 1
                }
                blocks.append(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }

            // Unordered list
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var items: [String] = []
                while idx < lines.count {
                    let t = lines[idx].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("- ") || t.hasPrefix("* ") {
                        items.append(String(t.dropFirst(2)))
                        idx += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(items: items, ordered: false))
                continue
            }

            // Ordered list
            if let firstOrdered = stripOrderedPrefix(trimmed) {
                var items: [String] = [firstOrdered]
                idx += 1
                while idx < lines.count {
                    let t = lines[idx].trimmingCharacters(in: .whitespaces)
                    if let next = stripOrderedPrefix(t) {
                        items.append(next)
                        idx += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(items: items, ordered: true))
                continue
            }

            // Paragraph. It always takes its first line: a line that no rule above accepts, such as
            // "#hashtag" or a heading that is still arriving ("##"), must not stop the parser from moving on.
            var paraLines: [String] = [line]
            idx += 1
            while idx < lines.count {
                let t = lines[idx].trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("```") || heading(t) != nil || t.hasPrefix(">") || t.hasPrefix("- ") || t.hasPrefix("* ") {
                    break
                }
                paraLines.append(lines[idx])
                idx += 1
            }
            blocks.append(.paragraph(paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let hashes = line.prefix(while: { $0 == "#" })
        let rest = line.dropFirst(hashes.count)
        guard (1...6).contains(hashes.count), rest.hasPrefix(" ") else { return nil }
        return .heading(level: hashes.count, text: String(rest.dropFirst()))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var working = line.trimmingCharacters(in: .whitespaces)
        if working.hasPrefix("|") { working.removeFirst() }
        if working.hasSuffix("|") { working.removeLast() }
        return working.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func stripOrderedPrefix(_ line: String) -> String? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty else { return nil }
        let remainder = line.dropFirst(digits.count)
        guard remainder.hasPrefix(". ") else { return nil }
        return String(remainder.dropFirst(2))
    }
}

private enum SimpleSyntaxHighlighter {
    private static let keywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "actor", "protocol", "import",
        "return", "if", "else", "guard", "for", "while", "switch", "case", "async", "await",
        "try", "catch", "throw", "public", "private", "internal", "static", "true", "false", "nil",
        "def", "from", "const", "function", "export", "default", "interface", "type", "SELECT", "FROM", "WHERE"
    ]

    static func highlight(_ code: String, language: String) -> AttributedString {
        var result = AttributedString(code)
        let ns = code as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        // Keywords
        if let regex = try? NSRegularExpression(pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\b"#) {
            for match in regex.matches(in: code, range: fullRange) {
                let word = ns.substring(with: match.range)
                if keywords.contains(word), let range = Range(match.range, in: code),
                   let attrRange = Range(range, in: result) {
                    result[attrRange].foregroundColor = SynoraTokens.Colors.syntaxKeyword
                }
            }
        }

        // Strings
        if let strRegex = try? NSRegularExpression(pattern: #"\"([^\"\\]|\\.)*\""#) {
            for match in strRegex.matches(in: code, range: fullRange) {
                if let range = Range(match.range, in: code), let attrRange = Range(range, in: result) {
                    result[attrRange].foregroundColor = SynoraTokens.Colors.syntaxString
                }
            }
        }

        // Line comments (`//` or `#`)
        let commentPattern = language.lowercased() == "python" || language.lowercased() == "bash" || language.lowercased() == "sh"
            ? #"#.*$"# : #"//.*$"#
        if let cRegex = try? NSRegularExpression(pattern: commentPattern, options: [.anchorsMatchLines]) {
            for match in cRegex.matches(in: code, range: fullRange) {
                if let range = Range(match.range, in: code), let attrRange = Range(range, in: result) {
                    result[attrRange].foregroundColor = .secondary
                }
            }
        }

        return result
    }
}
