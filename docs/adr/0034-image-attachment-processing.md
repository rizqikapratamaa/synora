# ADR-0034: Image Attachment Processing Pipeline

- **Status:** Accepted
- **Date:** 2026-12-29

## Context
Users import, drag-and-drop, and paste screenshots or photos in PNG, JPEG, HEIC, or WebP formats. Trusting file extensions allows malformed inputs, oversized high-DPI images exhaust unified memory and context tokens, EXIF orientation tags can rotate images incorrectly, and EXIF/GPS metadata poses privacy risks when sending images to cloud APIs.

## Decision
Implement `ImageProcessingService` using native macOS `ImageIO` (`CGImageSource` / `CGImageDestination`) and `CoreGraphics`:
1. Validate actual image headers/magic bytes rather than trusting extensions.
2. Enforce maximum source byte size (25 MB) and decoded pixel dimension safety limits.
3. Apply orientation transforms cleanly, optionally downscale to a configurable max dimension (default 1536 px for balanced memory/quality; user can choose Original Resolution), and re-encode with configurable quality.
4. Strip EXIF, GPS, TIFF, and IPTC metadata by default when preparing cloud-bound representations.
5. Record original dimensions, processed dimensions, preprocessing duration, and whether resizing/metadata stripping occurred.

## Alternatives Considered
1. **Raw `Data(contentsOf:)` base64 passthrough without validation or resizing:** Rejected due to memory pressure, HEIC incompatibility with cloud APIs, and EXIF privacy leakage.

## Consequences
- Safe, predictable memory usage and transparent preprocessing indicators in Chat and Inference Inspector.

## Implementation Implications
- Implemented in `Synora/Services/Vision/ImageProcessingService.swift`.
