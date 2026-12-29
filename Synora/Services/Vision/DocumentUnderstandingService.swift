import AppKit
import CoreGraphics
import Foundation
import PDFKit

public struct PDFInspectionInfo: Hashable, Sendable {
    public let fileURL: URL
    public let fileName: String
    public let pageCount: Int
    public let hasSelectableTextOnSamplePages: Bool

    public init(fileURL: URL, fileName: String, pageCount: Int, hasSelectableTextOnSamplePages: Bool) {
        self.fileURL = fileURL
        self.fileName = fileName
        self.pageCount = pageCount
        self.hasSelectableTextOnSamplePages = hasSelectableTextOnSamplePages
    }
}

public enum PDFExtractionMode: String, CaseIterable, Sendable, Identifiable {
    case embeddedText = "Text Extraction (PDFKit)"
    case scannedOCR = "Scanned OCR (Apple Vision)"
    case renderPagesAsImages = "Render Selected Pages as Images"

    public var id: String { rawValue }
}

public struct ExtractedDocumentResult: Sendable {
    public let contentPart: DocumentContentPart
    public let renderedImages: [MessageAttachment]

    public init(contentPart: DocumentContentPart, renderedImages: [MessageAttachment] = []) {
        self.contentPart = contentPart
        self.renderedImages = renderedImages
    }
}

/// Incremental native PDFKit + Apple Vision document understanding pipeline (Section 18).
/// Processes ONLY user-selected page ranges incrementally — never renders every page simultaneously.
public final class DocumentUnderstandingService: Sendable {
    private let ocrService: NativeOCRService

    public init(ocrService: NativeOCRService = NativeOCRService()) {
        self.ocrService = ocrService
    }

    public func inspectPDF(at url: URL) throws -> PDFInspectionInfo {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw InferenceError.unsupportedCapability("Unable to open PDF document '\(url.lastPathComponent)'.")
        }
        var sampleText = ""
        for idx in 0..<min(3, doc.pageCount) {
            if let pageText = doc.page(at: idx)?.string {
                sampleText += pageText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return PDFInspectionInfo(
            fileURL: url,
            fileName: url.lastPathComponent,
            pageCount: doc.pageCount,
            hasSelectableTextOnSamplePages: sampleText.count >= 20
        )
    }

    /// Extracts text, performs incremental page OCR, or renders selected pages (1-indexed, capped at 5 pages per vision turn).
    public func extract(
        from url: URL,
        pages: [Int],
        mode: PDFExtractionMode,
        imageOptions: ImageProcessingOptions = ImageProcessingOptions()
    ) async throws -> ExtractedDocumentResult {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw InferenceError.unsupportedCapability("Unable to open PDF document.")
        }

        let validPages = Array(Set(pages.filter { $0 >= 1 && $0 <= doc.pageCount })).sorted()
        let selected = validPages.isEmpty ? [1] : validPages

        switch mode {
        case .embeddedText:
            var sections: [String] = []
            for pageNumber in selected {
                let text = doc.page(at: pageNumber - 1)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                sections.append("--- Page \(pageNumber) of \(doc.pageCount) ---\n\(text.isEmpty ? "(No embedded text on this page — try Scanned OCR mode)" : text)")
            }
            return ExtractedDocumentResult(
                contentPart: DocumentContentPart(
                    fileName: url.lastPathComponent,
                    totalPages: doc.pageCount,
                    selectedPages: selected,
                    extractionMode: mode.rawValue,
                    extractedText: sections.joined(separator: "\n\n")
                )
            )

        case .scannedOCR:
            var sections: [String] = []
            for pageNumber in selected.prefix(10) {
                try Task.checkCancellation()
                guard let pngData = renderPageToPNG(doc: doc, pageIndex: pageNumber - 1, maxDimension: 1800) else { continue }
                let ocr = try await ocrService.recognizeText(in: pngData)
                sections.append("--- Page \(pageNumber) of \(doc.pageCount) (Apple Vision OCR) ---\n\(ocr.fullText)")
            }
            return ExtractedDocumentResult(
                contentPart: DocumentContentPart(
                    fileName: url.lastPathComponent,
                    totalPages: doc.pageCount,
                    selectedPages: Array(selected.prefix(10)),
                    extractionMode: mode.rawValue,
                    extractedText: sections.joined(separator: "\n\n")
                )
            )

        case .renderPagesAsImages:
            var rendered: [MessageAttachment] = []
            for pageNumber in selected.prefix(5) {
                try Task.checkCancellation()
                guard let pngData = renderPageToPNG(doc: doc, pageIndex: pageNumber - 1, maxDimension: imageOptions.maxDimensionPixels ?? 1536) else { continue }
                let processed = try ImageProcessingService.processImageData(
                    pngData,
                    fileName: "\(url.deletingPathExtension().lastPathComponent)-p\(pageNumber).png",
                    options: imageOptions
                )
                rendered.append(processed.attachment)
            }
            return ExtractedDocumentResult(
                contentPart: DocumentContentPart(
                    fileName: url.lastPathComponent,
                    totalPages: doc.pageCount,
                    selectedPages: Array(selected.prefix(5)),
                    extractionMode: mode.rawValue,
                    extractedText: "Rendered \(rendered.count) PDF page(s) as image attachments for vision-language analysis."
                ),
                renderedImages: rendered
            )
        }
    }

    private func renderPageToPNG(doc: PDFDocument, pageIndex: Int, maxDimension: Int) -> Data? {
        guard let page = doc.page(at: pageIndex) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(2.0, CGFloat(maxDimension) / max(bounds.width, bounds.height))
        let width = Int(max(1, bounds.width * scale))
        let height = Int(max(1, bounds.height * scale))

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: ctx)

        guard let cgImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }
}
