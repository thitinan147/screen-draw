import CoreGraphics
import Foundation

public enum CoordinateUnits: String, Codable, Equatable, Sendable {
    case pt
    case px
}

public enum DisplaySelector: Equatable, Sendable, Codable {
    case main
    case active
    case index(Int)

    public init?(argument: String) {
        let lower = argument.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "main":
            self = .main
        case "active":
            self = .active
        default:
            guard let idx = Int(lower), idx >= 0 else { return nil }
            self = .index(idx)
        }
    }

    public var stringValue: String {
        switch self {
        case .main: return "main"
        case .active: return "active"
        case .index(let idx): return String(idx)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intVal = try? container.decode(Int.self) {
            guard intVal >= 0 else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Display index must be non-negative"
                )
            }
            self = .index(intVal)
            return
        }
        let str = try container.decode(String.self)
        guard let parsed = DisplaySelector(argument: str) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid display selector '\(str)'. Expected main, active, or non-negative index."
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }
}

public struct DisplayDescriptor: Equatable, Sendable {
    public let id: CGDirectDisplayID
    public let frame: CGRect
    public let backingScaleFactor: CGFloat
    public let isMain: Bool

    public init(
        id: CGDirectDisplayID,
        frame: CGRect,
        backingScaleFactor: CGFloat = 1.0,
        isMain: Bool = false
    ) {
        self.id = id
        self.frame = frame
        self.backingScaleFactor = backingScaleFactor > 0 ? backingScaleFactor : 1.0
        self.isMain = isMain
    }

    public var bounds: CGRect {
        CGRect(origin: .zero, size: frame.size)
    }
}

public enum DisplayResolutionError: Error, LocalizedError, Equatable {
    case noDisplaysAvailable
    case indexOutOfRange(index: Int, count: Int)

    public var errorDescription: String? {
        switch self {
        case .noDisplaysAvailable:
            return "No displays available"
        case .indexOutOfRange(let index, let count):
            return "Display index \(index) out of range (available: 0..<\(count))"
        }
    }
}

public enum InkCoordinates {
    public static func resolveDisplay(
        selector: DisplaySelector,
        displays: [DisplayDescriptor],
        activeDisplayID: CGDirectDisplayID? = nil
    ) throws -> DisplayDescriptor {
        guard !displays.isEmpty else {
            throw DisplayResolutionError.noDisplaysAvailable
        }
        switch selector {
        case .main:
            return displays.first(where: { $0.isMain }) ?? displays[0]
        case .active:
            if let activeDisplayID,
               let match = displays.first(where: { $0.id == activeDisplayID })
            {
                return match
            }
            return displays.first(where: { $0.isMain }) ?? displays[0]
        case .index(let idx):
            guard displays.indices.contains(idx) else {
                throw DisplayResolutionError.indexOutOfRange(index: idx, count: displays.count)
            }
            return displays[idx]
        }
    }

    public static func toCanvasPoint(
        _ point: CGPoint,
        units: CoordinateUnits,
        display: DisplayDescriptor
    ) -> CGPoint {
        let divisor: CGFloat = (units == .px) ? display.backingScaleFactor : 1.0
        let xPt = point.x / divisor
        let yPtFromTop = point.y / divisor
        return CGPoint(x: xPt, y: display.frame.height - yPtFromTop)
    }

    public static func toCanvasRect(
        _ rect: CGRect,
        units: CoordinateUnits,
        display: DisplayDescriptor
    ) -> CGRect {
        let divisor: CGFloat = (units == .px) ? display.backingScaleFactor : 1.0
        let std = rect.standardized
        let xPt = std.origin.x / divisor
        let yPtFromTop = std.origin.y / divisor
        let wPt = std.size.width / divisor
        let hPt = std.size.height / divisor
        return CGRect(
            x: xPt,
            y: display.frame.height - yPtFromTop - hPt,
            width: wPt,
            height: hPt
        )
    }

    public static func toImageCGPoint(
        _ point: CGPoint,
        units: CoordinateUnits,
        scale: CGFloat,
        canvasHeight: CGFloat
    ) -> CGPoint {
        let factor: CGFloat = (units == .pt) ? max(scale, 0.0001) : 1.0
        let xPx = point.x * factor
        let yPxFromTop = point.y * factor
        return CGPoint(x: xPx, y: canvasHeight - yPxFromTop)
    }

    public static func toImageCGRect(
        _ rect: CGRect,
        units: CoordinateUnits,
        scale: CGFloat,
        canvasHeight: CGFloat
    ) -> CGRect {
        let factor: CGFloat = (units == .pt) ? max(scale, 0.0001) : 1.0
        let std = rect.standardized
        let xPx = std.origin.x * factor
        let yPxFromTop = std.origin.y * factor
        let wPx = std.size.width * factor
        let hPx = std.size.height * factor
        return CGRect(
            x: xPx,
            y: canvasHeight - yPxFromTop - hPx,
            width: wPx,
            height: hPx
        )
    }
}
