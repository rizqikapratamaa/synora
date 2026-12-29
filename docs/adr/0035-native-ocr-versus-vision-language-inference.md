# ADR-0035: Native OCR Versus Vision-Language Inference

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Extracting visible text from screenshots, error dialogs, receipts, or scanned PDFs does not require loading a multi-gigabyte vision-language model into unified memory. Apple's Vision framework provides fast, accurate, zero-download local OCR on Apple Silicon.

## Decision
Implement `NativeOCRService` conforming to `OpticalCharacterRecognitionProvider` using Apple's `Vision` framework (`VNRecognizeTextRequest`, `.accurate` recognition level, language correction, dynamic supported language discovery). Give users explicit choice between:
1. **Native OCR** (extract text locally and insert into composer or copy, without loading a VLM).
2. **Vision-Language Analysis** (send image directly to a vision-capable model).
3. **Combined OCR + Vision** (include both the OCR text excerpt and the image, explicitly labeling OCR text separately from model interpretation).

## Alternatives Considered
1. **Routing all image text extraction through Ollama VLMs:** Rejected as slow and memory-heavy for simple text extraction.

## Consequences
- Instant offline text extraction with negligible RAM overhead and honest separation of OCR results vs. LLM interpretations.

## Implementation Implications
- Implemented in `Synora/Services/Vision/NativeOCRService.swift` and `DocumentUnderstandingService.swift`.
