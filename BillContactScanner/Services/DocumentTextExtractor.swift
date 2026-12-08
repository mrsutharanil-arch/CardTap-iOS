import CoreGraphics
import Foundation
import ImageIO
import UIKit
import Vision

struct RecognizedTextLine: Hashable {
    let text: String
    /// Normalized Vision bounding box (0...1, origin at bottom-left).
    let boundingBox: CGRect
}

enum DocumentTextExtractorError: LocalizedError {
    case invalidImage
    case noTextDetected

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "Could not read image data for text scanning."
        case .noTextDetected:
            return "No readable text found. Try moving closer with good lighting."
        }
    }
}

final class DocumentTextExtractor {
    func extractTextLines(from images: [UIImage]) async throws -> [RecognizedTextLine] {
        guard !images.isEmpty else {
            throw DocumentTextExtractorError.invalidImage
        }

        return try await Task.detached(priority: .userInitiated) {
            var allLines: [RecognizedTextLine] = []
            for image in images {
                let pageLines = try Self.recognizeTextLines(in: image)
                allLines.append(contentsOf: pageLines)
            }
            let cleaned = allLines.compactMap { item -> RecognizedTextLine? in
                let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return RecognizedTextLine(text: text, boundingBox: item.boundingBox)
            }
            if cleaned.isEmpty {
                throw DocumentTextExtractorError.noTextDetected
            }
            return cleaned
        }.value
    }

    private static func recognizeTextLines(in image: UIImage) throws -> [RecognizedTextLine] {
        let prepared = downscaleIfNeeded(image, maxDimension: 2200)
        guard let cgImage = prepared.cgImage else {
            throw DocumentTextExtractorError.invalidImage
        }

        let orientation = cgImageOrientation(for: prepared.imageOrientation)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.010

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        try handler.perform([request])

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        // Vision bounding boxes use bottom-left origin; sort top-to-bottom, then left-to-right.
        let sorted = observations.sorted { lhs, rhs in
            let yDiff = abs(lhs.boundingBox.midY - rhs.boundingBox.midY)
            if yDiff > 0.015 {
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }

        return sorted.compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return RecognizedTextLine(text: text, boundingBox: observation.boundingBox)
        }
    }

    private static func downscaleIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }

        let scale = maxDimension / longest
        let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    private static func cgImageOrientation(for orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
