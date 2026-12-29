import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageProcessingError: LocalizedError, Equatable, Sendable {
    case emptyInput
    case fileTooLarge(byteCount: Int, maxBytes: Int)
    case invalidImageData
    case unsupportedFormat(String)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .emptyInput: "Image data is empty."
        case .fileTooLarge(let actual, let max):
            "Image size (\(SynoraFormatter.diskBytes(Int64(actual)))) exceeds the safety limit (\(SynoraFormatter.diskBytes(Int64(max))))."
        case .invalidImageData:
            "File contents are not a valid, readable image."
        case .unsupportedFormat(let format):
            "Unsupported image format: \(format)."
        case .encodingFailed:
            "Failed to encode processed image."
        }
    }
}

public struct ProcessedImageResult: Sendable {
    public let attachment: MessageAttachment
    public let rawProcessedData: Data
    public let preprocessingDurationSeconds: Double
    public let originalByteCount: Int

    public init(
        attachment: MessageAttachment,
        rawProcessedData: Data,
        preprocessingDurationSeconds: Double,
        originalByteCount: Int
    ) {
        self.attachment = attachment
        self.rawProcessedData = rawProcessedData
        self.preprocessingDurationSeconds = preprocessingDurationSeconds
        self.originalByteCount = originalByteCount
    }
}

/// Native macOS `ImageIO` + `CoreGraphics` image validator, resizer, orientation normalizer,
/// and EXIF/GPS metadata stripper (ADR-0034 & ADR-0037).
public enum ImageProcessingService {
    public static let maxSourceByteCount = 25 * 1024 * 1024 // 25 MB source guard
    public static let maxDecodedDimension = 8192

    /// Validates actual image contents (magic bytes/ImageIO container — never trusting extensions),
    /// normalizes orientation, optionally resizes, and strips sensitive EXIF/GPS metadata by default.
    public static func processImageData(
        _ data: Data,
        fileName: String,
        options: ImageProcessingOptions = ImageProcessingOptions(),
        forCloudTransfer: Bool = false
    ) throws -> ProcessedImageResult {
        let clock = ContinuousClock.now
        guard !data.isEmpty else { throw ImageProcessingError.emptyInput }
        guard data.count <= maxSourceByteCount else {
            throw ImageProcessingError.fileTooLarge(byteCount: data.count, maxBytes: maxSourceByteCount)
        }

        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let uti = CGImageSourceGetType(source) as String? else {
            throw ImageProcessingError.invalidImageData
        }

        let supportedUTIs: Set<String> = [
            UTType.png.identifier,
            UTType.jpeg.identifier,
            UTType.heic.identifier,
            UTType.webP.identifier,
            UTType.gif.identifier,
            UTType.tiff.identifier,
            UTType.bmp.identifier
        ]
        guard supportedUTIs.contains(uti) else {
            throw ImageProcessingError.unsupportedFormat(uti)
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawWidth = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rawHeight = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        guard rawWidth > 0, rawHeight > 0 else {
            throw ImageProcessingError.invalidImageData
        }

        // Account for EXIF orientation swapping width/height (orientations 5,6,7,8)
        let orientationVal = (properties?[kCGImagePropertyOrientation] as? Int) ?? 1
        let swapsAxes = (5...8).contains(orientationVal)
        let origDims = ImageDimensions(
            width: swapsAxes ? rawHeight : rawWidth,
            height: swapsAxes ? rawWidth : rawHeight
        )

        let targetMaxDim: Int
        if options.preserveOriginalResolution {
            targetMaxDim = max(origDims.width, origDims.height)
        } else {
            targetMaxDim = min(maxDecodedDimension, options.maxDimensionPixels ?? 1536)
        }
        let maxOrig = max(origDims.width, origDims.height)
        let needsResize = maxOrig > targetMaxDim
        let needsFormatConversion = (uti == UTType.heic.identifier || uti == UTType.tiff.identifier || uti == UTType.bmp.identifier)
        let stripMetadata = forCloudTransfer ? true : options.stripMetadataForCloud

        let thumbnailOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // Preserves EXIF orientation accurately
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxDecodedDimension, needsResize ? targetMaxDim : maxOrig)
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOpts as CFDictionary) else {
            throw ImageProcessingError.invalidImageData
        }

        let processedDims = ImageDimensions(width: cgImage.width, height: cgImage.height)
        let outputIsPNG = (uti == UTType.png.identifier || uti == UTType.gif.identifier) && !needsResize && data.count <= 2 * 1024 * 1024
        let outUTI = outputIsPNG ? UTType.png.identifier : UTType.jpeg.identifier
        let outMIME = outputIsPNG ? "image/png" : "image/jpeg"

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, outUTI as CFString, 1, nil) else {
            throw ImageProcessingError.encodingFailed
        }

        // Deliberately omit EXIF/GPS/IPTC dictionaries so metadata is stripped cleanly
        var destProps: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: options.jpegQuality
        ]
        if !stripMetadata, let props = properties {
            if let exif = props[kCGImagePropertyExifDictionary] {
                destProps[kCGImagePropertyExifDictionary] = exif
            }
        }
        CGImageDestinationAddImage(dest, cgImage, destProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageProcessingError.encodingFailed
        }

        let finalData = mutableData as Data
        let elapsed = seconds(from: clock.duration(to: .now))

        let cleanName: String
        if needsFormatConversion && fileName.lowercased().hasSuffix(".heic") {
            cleanName = String(fileName.dropLast(5)) + ".jpg"
        } else {
            cleanName = fileName
        }

        let attachment = MessageAttachment(
            fileName: cleanName,
            mimeType: outMIME,
            byteCount: finalData.count,
            base64Data: finalData.base64EncodedString(),
            originalDimensions: origDims,
            processedDimensions: processedDims,
            wasResized: needsResize,
            metadataStripped: stripMetadata
        )

        return ProcessedImageResult(
            attachment: attachment,
            rawProcessedData: finalData,
            preprocessingDurationSeconds: elapsed,
            originalByteCount: data.count
        )
    }

    public static func processImageURL(
        _ url: URL,
        options: ImageProcessingOptions = ImageProcessingOptions(),
        forCloudTransfer: Bool = false
    ) throws -> ProcessedImageResult {
        let data = try Data(contentsOf: url)
        return try processImageData(
            data,
            fileName: url.lastPathComponent,
            options: options,
            forCloudTransfer: forCloudTransfer
        )
    }

    /// Reads a pasted screenshot or copied image directly from macOS `NSPasteboard`.
    @MainActor
    public static func extractClipboardImage(
        options: ImageProcessingOptions = ImageProcessingOptions(),
        forCloudTransfer: Bool = false
    ) throws -> ProcessedImageResult? {
        let pb = NSPasteboard.general
        if let pngData = pb.data(forType: .png) {
            return try processImageData(pngData, fileName: "clipboard-image.png", options: options, forCloudTransfer: forCloudTransfer)
        }
        if let tiffData = pb.data(forType: .tiff) {
            return try processImageData(tiffData, fileName: "clipboard-screenshot.png", options: options, forCloudTransfer: forCloudTransfer)
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], let first = urls.first {
            let ext = first.pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "heic", "webp", "gif"].contains(ext) {
                return try processImageURL(first, options: options, forCloudTransfer: forCloudTransfer)
            }
        }
        return nil
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
