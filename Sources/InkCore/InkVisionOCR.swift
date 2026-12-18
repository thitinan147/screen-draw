import CoreGraphics
import Foundation
import ImageIO
import Vision

public struct OCRBoundingBox: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct OCRMatch: Codable, Equatable, Sendable {
    public let text: String
    public let bbox: OCRBoundingBox
    public let confidence: Float

    public init(text: String, bbox: OCRBoundingBox, confidence: Float) {
        self.text = text
        self.bbox = bbox
        self.confidence = confidence
    }
}

public struct OCRFindResult: Codable, Equatable, Sendable {
    public let imageWidth: Int
    public let imageHeight: Int
    public let matches: [OCRMatch]

    public init(imageWidth: Int, imageHeight: Int, matches: [OCRMatch]) {
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.matches = matches
    }
}

public enum InkOCRError: Error, LocalizedError, Equatable {
    case emptyQuery
    case invalidNth(Int)
    case unreadableImage(String)
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Search text cannot be empty."
        case .invalidNth(let value):
            return "--nth must be a positive integer (>= 1), got \(value)."
        case .unreadableImage(let path):
            return "Could not decode image at '\(path)'."
        case .recognitionFailed(let detail):
            return "Vision OCR failed: \(detail)"
        }
    }
}

public enum InkVisionOCR {
    public static func find(
        in imageURL: URL,
        query: String,
        nth: Int? = nil
    ) throws -> OCRFindResult {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw InkOCRError.unreadableImage(imageURL.path)
        }
        return try find(in: cgImage, query: query, nth: nth)
    }

    public static func find(
        in cgImage: CGImage,
        query: String,
        nth: Int? = nil
    ) throws -> OCRFindResult {
        guard !query.isEmpty else {
            throw InkOCRError.emptyQuery
        }
        if let nth, nth < 1 {
            throw InkOCRError.invalidNth(nth)
        }

        let imageWidth = cgImage.width
        let imageHeight = cgImage.height

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw InkOCRError.recognitionFailed(error.localizedDescription)
        }

        let observations = request.results ?? []
        var matches: [OCRMatch] = []

        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let fullText = candidate.string
            var searchStart = fullText.startIndex
            while searchStart < fullText.endIndex,
                  let range = fullText.range(
                      of: query,
                      options: [.caseInsensitive],
                      range: searchStart..<fullText.endIndex
                  )
            {
                let boxObservation = try? candidate.boundingBox(for: range)
                let normalized = boxObservation?.boundingBox ?? observation.boundingBox
                let bbox = normalizedBottomLeftToTopLeftPixels(
                    normalized,
                    imageWidth: imageWidth,
                    imageHeight: imageHeight
                )
                matches.append(
                    OCRMatch(
                        text: String(fullText[range]),
                        bbox: bbox,
                        confidence: candidate.confidence
                    )
                )
                searchStart = range.upperBound
            }
        }

        matches.sort { lhs, rhs in
            let lineTolerance = max(lhs.bbox.height, rhs.bbox.height) * 0.5
            if abs(lhs.bbox.y - rhs.bbox.y) > lineTolerance {
                return lhs.bbox.y < rhs.bbox.y
            }
            return lhs.bbox.x < rhs.bbox.x
        }

        if let nth {
            let index = nth - 1
            let selected = matches.indices.contains(index) ? [matches[index]] : []
            return OCRFindResult(
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                matches: selected
            )
        }

        return OCRFindResult(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            matches: matches
        )
    }

    public static func normalizedBottomLeftToTopLeftPixels(
        _ normalized: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> OCRBoundingBox {
        let w = Double(imageWidth)
        let h = Double(imageHeight)
        let x = normalized.origin.x * w
        let y = (1.0 - normalized.origin.y - normalized.size.height) * h
        let width = normalized.size.width * w
        let height = normalized.size.height * h
        return OCRBoundingBox(
            x: roundToTenth(x),
            y: roundToTenth(y),
            width: roundToTenth(width),
            height: roundToTenth(height)
        )
    }

    private static func roundToTenth(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
