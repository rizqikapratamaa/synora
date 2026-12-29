import SwiftUI

/// Edits an earlier message, either in a new branch or by replacing what follows.
struct EditMessageSheet: View {
    let message: ChatMessage
    let viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    init(message: ChatMessage, viewModel: ChatViewModel) {
        self.message = message
        self.viewModel = viewModel
        self._draft = State(initialValue: message.content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SectionHeader("Edit message", subtitle: "A new branch keeps this chat as it is. Replacing deletes everything after this message.")
            SynoraGrowingTextEditor(text: $draft, prompt: "Message")
                .frame(minHeight: SynoraTokens.Size.thumbnailHeight, alignment: .top)
                .padding(SynoraTokens.Spacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: SynoraTokens.Radius.control, style: .continuous)
                        .fill(SynoraTokens.Colors.controlFill)
                )
            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Replace and Regenerate") {
                    dismiss()
                    Task { await viewModel.editMessageByTruncating(messageID: message.id, newContent: draft) }
                }
                .buttonStyle(SynoraDestructiveButtonStyle())
                Button("Create Branch") {
                    dismiss()
                    Task { await viewModel.editMessageByBranching(messageID: message.id, newContent: draft) }
                }
                .buttonStyle(SynoraPrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(SynoraTokens.Spacing.xl)
        .frame(width: SynoraTokens.Size.sheetWidth)
    }
}

/// Chooses pages and how to read them before a PDF is added to the message.
struct PDFImportSheet: View {
    let info: PDFInspectionInfo
    let viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode: PDFExtractionMode
    @State private var pageRange: String

    init(info: PDFInspectionInfo, viewModel: ChatViewModel) {
        self.info = info
        self.viewModel = viewModel
        self._mode = State(initialValue: info.hasSelectableTextOnSamplePages ? .embeddedText : .scannedOCR)
        self._pageRange = State(initialValue: info.pageCount == 1 ? "1" : "1-\(min(3, info.pageCount))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SynoraTokens.Spacing.md) {
            SectionHeader("Add \(info.fileName)", subtitle: "\(info.pageCount == 1 ? "1 page" : "\(info.pageCount) pages"). \(info.hasSelectableTextOnSamplePages ? "It contains selectable text." : "It looks scanned, so text recognition works best.")")
            Picker("Read as", selection: $mode) {
                ForEach(PDFExtractionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            TextField("Pages, for example 1-3 or 1,2,5", text: $pageRange)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SynoraSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Add to Message") {
                    let pages = PageRange.parse(pageRange, pageCount: info.pageCount)
                    dismiss()
                    Task { await viewModel.importPDFDocument(url: info.fileURL, pages: pages, mode: mode) }
                }
                .buttonStyle(SynoraPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(SynoraTokens.Spacing.xl)
        .frame(width: SynoraTokens.Size.sheetWidth)
    }
}

enum PageRange {
    /// Reads "1-3, 5" as sorted page numbers inside the document. Falls back to page 1.
    static func parse(_ input: String, pageCount: Int) -> [Int] {
        var pages: Set<Int> = []
        for token in input.split(separator: ",") {
            let bounds = token.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if token.contains("-") {
                guard bounds.count == 2, bounds[0] <= bounds[1] else { continue }
                let first = max(1, bounds[0]), last = min(pageCount, bounds[1])
                if first <= last { pages.formUnion(first...last) }
            } else if let page = bounds.first, (1...max(1, pageCount)).contains(page) {
                pages.insert(page)
            }
        }
        return pages.isEmpty ? [1] : pages.sorted()
    }
}
