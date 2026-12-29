import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Native offline Optical Character Recognition using Apple's `Vision` framework (ADR-0035).
/// Extracts visible text from screenshots, photos, and scanned pages without loading a vision-language model.
public final class NativeOCRService: OpticalCharacterRecognitionProvider, Sendable {
    public let providerID: ProviderID = .appleVisionOCR
    public let displayName = "Apple Vision OCR (Native)"
    public let executionLocation: ExecutionLocation = .nativeOS

    public init() {}

    public func supportedLanguages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
    }

    public func recognizeText(in imageData: Data, languages: [String] = []) async throws -> OCRRecognitionResult {
        let clock = ContinuousClock.now
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageProcessingError.invalidImageData
        }

        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            if !languages.isEmpty {
                request.recognitionLanguages = languages
            } else {
                request.automaticallyDetectsLanguage = true
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])

            let observations = request.results ?? []
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            let elapsed = Self.seconds(from: clock.duration(to: .now))

            return OCRRecognitionResult(
                fullText: lines.joined(separator: "\n"),
                lines: lines,
                recognizedLanguages: request.recognitionLanguages,
                durationSeconds: elapsed
            )
        }.value
    }

    private static func seconds(from duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) / 1e18
    }
}
