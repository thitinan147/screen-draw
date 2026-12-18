import AppKit
import CoreGraphics
import Foundation

public struct InkRGBA: Codable, Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var luminance: Double {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    public var isDark: Bool { luminance < 0.15 }
    public var isLight: Bool { luminance > 0.70 }

    public func withAlpha(_ alpha: Double) -> InkRGBA {
        InkRGBA(r: r, g: g, b: b, a: alpha)
    }

    public static func parse(_ raw: String) -> InkRGBA? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch trimmed {
        case "red", "1":
            return InkRGBA(r: 1.00, g: 0.23, b: 0.19)
        case "yellow", "2":
            return InkRGBA(r: 1.00, g: 0.80, b: 0.00)
        case "green", "3":
            return InkRGBA(r: 0.20, g: 0.78, b: 0.35)
        case "blue", "4":
            return InkRGBA(r: 0.00, g: 0.48, b: 1.00)
        case "white", "5":
            return InkRGBA(r: 1.00, g: 1.00, b: 1.00)
        case "black", "6":
            return InkRGBA(r: 0.00, g: 0.00, b: 0.00)
        default:
            break
        }
        if trimmed.hasPrefix("#") {
            let hex = String(trimmed.dropFirst())
            return parseHex(hex)
        }
        return nil
    }

    private static func parseHex(_ hex: String) -> InkRGBA? {
        let chars = Array(hex)
        switch chars.count {
        case 3:
            guard let r = hexByte(chars[0], chars[0]),
                  let g = hexByte(chars[1], chars[1]),
                  let b = hexByte(chars[2], chars[2])
            else { return nil }
            return InkRGBA(r: r, g: g, b: b, a: 1.0)
        case 6:
            guard let r = hexByte(chars[0], chars[1]),
                  let g = hexByte(chars[2], chars[3]),
                  let b = hexByte(chars[4], chars[5])
            else { return nil }
            return InkRGBA(r: r, g: g, b: b, a: 1.0)
        case 8:
            guard let r = hexByte(chars[0], chars[1]),
                  let g = hexByte(chars[2], chars[3]),
                  let b = hexByte(chars[4], chars[5]),
                  let a = hexByte(chars[6], chars[7])
            else { return nil }
            return InkRGBA(r: r, g: g, b: b, a: a)
        default:
            return nil
        }
    }

    private static func hexByte(_ hi: Character, _ lo: Character) -> Double? {
        guard let value = UInt8(String([hi, lo]), radix: 16) else { return nil }
        return Double(value) / 255.0
    }
}

public struct InkSpecPoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    private enum CodingKeys: String, CodingKey {
        case x, y
    }

    public init(from decoder: Decoder) throws {
        if let keyed = try? decoder.container(keyedBy: CodingKeys.self) {
            self.x = try keyed.decode(Double.self, forKey: .x)
            self.y = try keyed.decode(Double.self, forKey: .y)
            return
        }
        var unkeyed = try decoder.unkeyedContainer()
        self.x = try unkeyed.decode(Double.self)
        self.y = try unkeyed.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
    }
}

public struct InkSpecRect: Codable, Equatable, Sendable {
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

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum InkMarkKind: String, Codable, Equatable, Sendable {
    case freehand
    case highlighter
    case arrow
    case rect
    case redact
    case badge
    case text

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch raw {
        case "freehand", "pen":
            self = .freehand
        case "highlighter", "highlight":
            self = .highlighter
        case "arrow":
            self = .arrow
        case "rect", "rectangle", "box":
            self = .rect
        case "redact":
            self = .redact
        case "badge", "number":
            self = .badge
        case "text", "label":
            self = .text
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown mark type '\(raw)'. Expected: freehand, highlighter, arrow, rect, redact, badge, text."
            )
        }
    }
}

public enum InkSpecError: Error, LocalizedError, Equatable {
    case invalidColor(String)
    case missingField(type: String, field: String)
    case invalidValue(type: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .invalidColor(let value):
            return "Invalid color '\(value)'. Use red, yellow, green, blue, white, black, 1-6, or #RRGGBB."
        case .missingField(let type, let field):
            return "Mark '\(type)' is missing required field '\(field)'."
        case .invalidValue(let type, let detail):
            return "Mark '\(type)' has invalid value: \(detail)."
        }
    }
}

public struct InkMarkSpec: Codable, Equatable, Sendable {
    public var type: InkMarkKind
    public var color: String?
    public var size: Int?
    public var points: [InkSpecPoint]?
    public var from: InkSpecPoint?
    public var to: InkSpecPoint?
    public var x: Double?
    public var y: Double?
    public var width: Double?
    public var height: Double?
    public var x1: Double?
    public var y1: Double?
    public var x2: Double?
    public var y2: Double?
    public var rect: InkSpecRect?
    public var bbox: InkSpecRect?
    public var center: InkSpecPoint?
    public var position: InkSpecPoint?
    public var number: Int?
    public var text: String?

    public init(
        type: InkMarkKind,
        color: String? = nil,
        size: Int? = nil,
        points: [InkSpecPoint]? = nil,
        from: InkSpecPoint? = nil,
        to: InkSpecPoint? = nil,
        x: Double? = nil,
        y: Double? = nil,
        width: Double? = nil,
        height: Double? = nil,
        rect: InkSpecRect? = nil,
        bbox: InkSpecRect? = nil,
        center: InkSpecPoint? = nil,
        position: InkSpecPoint? = nil,
        number: Int? = nil,
        text: String? = nil
    ) {
        self.type = type
        self.color = color
        self.size = size
        self.points = points
        self.from = from
        self.to = to
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.rect = rect
        self.bbox = bbox
        self.center = center
        self.position = position
        self.number = number
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case type, color, size, sizeLevel, points, from, to
        case x, y, width, height, x1, y1, x2, y2
        case rect, bbox, center, position, at, number, text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.type = try c.decode(InkMarkKind.self, forKey: .type)
        if let strColor = try? c.decode(String.self, forKey: .color) {
            self.color = strColor
        } else if let intColor = try? c.decode(Int.self, forKey: .color) {
            self.color = String(intColor)
        } else {
            self.color = nil
        }
        self.size = Self.decodeSize(from: c)
        self.points = try c.decodeIfPresent([InkSpecPoint].self, forKey: .points)
        self.from = try c.decodeIfPresent(InkSpecPoint.self, forKey: .from)
        self.to = try c.decodeIfPresent(InkSpecPoint.self, forKey: .to)
        self.x = try c.decodeIfPresent(Double.self, forKey: .x)
        self.y = try c.decodeIfPresent(Double.self, forKey: .y)
        self.width = try c.decodeIfPresent(Double.self, forKey: .width)
        self.height = try c.decodeIfPresent(Double.self, forKey: .height)
        self.x1 = try c.decodeIfPresent(Double.self, forKey: .x1)
        self.y1 = try c.decodeIfPresent(Double.self, forKey: .y1)
        self.x2 = try c.decodeIfPresent(Double.self, forKey: .x2)
        self.y2 = try c.decodeIfPresent(Double.self, forKey: .y2)
        self.rect = try c.decodeIfPresent(InkSpecRect.self, forKey: .rect)
        self.bbox = try c.decodeIfPresent(InkSpecRect.self, forKey: .bbox)
        self.center = try c.decodeIfPresent(InkSpecPoint.self, forKey: .center)
        self.position = try c.decodeIfPresent(InkSpecPoint.self, forKey: .position)
            ?? (try c.decodeIfPresent(InkSpecPoint.self, forKey: .at))
        self.number = try c.decodeIfPresent(Int.self, forKey: .number)
        self.text = try c.decodeIfPresent(String.self, forKey: .text)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(size, forKey: .size)
        try c.encodeIfPresent(points, forKey: .points)
        try c.encodeIfPresent(from, forKey: .from)
        try c.encodeIfPresent(to, forKey: .to)
        try c.encodeIfPresent(x, forKey: .x)
        try c.encodeIfPresent(y, forKey: .y)
        try c.encodeIfPresent(width, forKey: .width)
        try c.encodeIfPresent(height, forKey: .height)
        try c.encodeIfPresent(x1, forKey: .x1)
        try c.encodeIfPresent(y1, forKey: .y1)
        try c.encodeIfPresent(x2, forKey: .x2)
        try c.encodeIfPresent(y2, forKey: .y2)
        try c.encodeIfPresent(rect, forKey: .rect)
        try c.encodeIfPresent(bbox, forKey: .bbox)
        try c.encodeIfPresent(center, forKey: .center)
        try c.encodeIfPresent(position, forKey: .position)
        try c.encodeIfPresent(number, forKey: .number)
        try c.encodeIfPresent(text, forKey: .text)
    }

    private static func decodeSize(from c: KeyedDecodingContainer<CodingKeys>) -> Int? {
        if let level = try? c.decode(Int.self, forKey: .size) {
            return InkSizeLadder.clamped(level)
        }
        if let level = try? c.decode(Int.self, forKey: .sizeLevel) {
            return InkSizeLadder.clamped(level)
        }
        if let name = try? c.decode(String.self, forKey: .size) {
            switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "xs", "0": return 0
            case "sm", "small", "1": return 1
            case "md", "medium", "2": return 2
            case "lg", "large", "3": return 3
            case "xl", "4": return 4
            default: return nil
            }
        }
        return nil
    }

    public func resolvedRGBA() throws -> InkRGBA {
        if let color {
            guard let parsed = InkRGBA.parse(color) else {
                throw InkSpecError.invalidColor(color)
            }
            return parsed
        }
        switch type {
        case .highlighter:
            return InkRGBA(r: 1.00, g: 0.80, b: 0.00)
        case .redact:
            return InkRGBA(r: 0.00, g: 0.00, b: 0.00)
        default:
            return InkRGBA(r: 1.00, g: 0.23, b: 0.19)
        }
    }

    public var resolvedSizeLevel: Int {
        InkSizeLadder.clamped(size ?? InkSizeLadder.defaultLevel)
    }

    public func resolvedPoints() throws -> [CGPoint] {
        guard let points, !points.isEmpty else {
            throw InkSpecError.missingField(type: type.rawValue, field: "points")
        }
        return points.map(\.cgPoint)
    }

    public func resolvedArrowEndpoints() throws -> (from: CGPoint, to: CGPoint) {
        if let from, let to {
            return (from.cgPoint, to.cgPoint)
        }
        if let x1, let y1, let x2, let y2 {
            return (CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2))
        }
        throw InkSpecError.missingField(type: type.rawValue, field: "from/to")
    }

    public func resolvedRect() throws -> CGRect {
        if let rect {
            return rect.cgRect
        }
        if let bbox {
            return bbox.cgRect
        }
        if let x, let y, let width, let height {
            return CGRect(x: x, y: y, width: width, height: height)
        }
        throw InkSpecError.missingField(type: type.rawValue, field: "x, y, width, height (or rect/bbox)")
    }

    public func resolvedBadgeCenter() throws -> CGPoint {
        if let center {
            return center.cgPoint
        }
        if let position {
            return position.cgPoint
        }
        if let x, let y {
            return CGPoint(x: x, y: y)
        }
        throw InkSpecError.missingField(type: type.rawValue, field: "center or x/y")
    }

    public func resolvedTextPosition() throws -> CGPoint {
        if let position {
            return position.cgPoint
        }
        if let x, let y {
            return CGPoint(x: x, y: y)
        }
        throw InkSpecError.missingField(type: type.rawValue, field: "position or x/y")
    }

    public func resolvedTextString() throws -> String {
        guard let text, !text.isEmpty else {
            throw InkSpecError.missingField(type: type.rawValue, field: "text")
        }
        return text
    }

    public func validate() throws {
        _ = try resolvedRGBA()
        switch type {
        case .freehand, .highlighter:
            _ = try resolvedPoints()
        case .arrow:
            _ = try resolvedArrowEndpoints()
        case .rect, .redact:
            let r = try resolvedRect()
            guard r.width != 0 || r.height != 0 else {
                throw InkSpecError.invalidValue(type: type.rawValue, detail: "width and height cannot both be 0")
            }
        case .badge:
            _ = try resolvedBadgeCenter()
            if let number, number < 1 {
                throw InkSpecError.invalidValue(type: type.rawValue, detail: "badge number must be >= 1")
            }
        case .text:
            _ = try resolvedTextString()
            _ = try resolvedTextPosition()
        }
    }

    public func toInkMark(
        display: DisplayDescriptor,
        units: CoordinateUnits,
        group: String?,
        expiresAt: Date?,
        fadeDuration: TimeInterval,
        nextBadgeNumber: () -> Int
    ) throws -> InkMark {
        let rgba = try resolvedRGBA()
        let level = resolvedSizeLevel
        let preset = InkSizeLadder.preset(for: level)

        let shape: InkShape
        switch type {
        case .freehand:
            let pts = try resolvedPoints().map {
                InkCoordinates.toCanvasPoint($0, units: units, display: display)
            }
            shape = .pen(pts)
        case .highlighter:
            let pts = try resolvedPoints().map {
                InkCoordinates.toCanvasPoint($0, units: units, display: display)
            }
            shape = .highlighter(pts)
        case .arrow:
            let endpoints = try resolvedArrowEndpoints()
            let fromPt = InkCoordinates.toCanvasPoint(endpoints.from, units: units, display: display)
            let toPt = InkCoordinates.toCanvasPoint(endpoints.to, units: units, display: display)
            shape = .arrow(from: fromPt, to: toPt)
        case .rect:
            let rect = try resolvedRect()
            let canvasRect = InkCoordinates.toCanvasRect(rect, units: units, display: display)
            shape = .box(canvasRect)
        case .redact:
            let rect = try resolvedRect()
            let canvasRect = InkCoordinates.toCanvasRect(rect, units: units, display: display)
            shape = .redact(canvasRect)
        case .badge:
            let center = InkCoordinates.toCanvasPoint(
                try resolvedBadgeCenter(),
                units: units,
                display: display
            )
            let badgeNumber = number ?? nextBadgeNumber()
            shape = .badge(number: badgeNumber, center: center)
        case .text:
            let str = try resolvedTextString()
            let topLeft = InkCoordinates.toCanvasPoint(
                try resolvedTextPosition(),
                units: units,
                display: display
            )
            let divisor: CGFloat = (units == .px) ? display.backingScaleFactor : 1.0
            let maxWidth = width.map { CGFloat($0) / divisor }
            let frame = InkText.fittedFrame(
                for: str,
                topLeft: topLeft,
                canvasBounds: display.bounds,
                fontSize: preset.fontSize,
                maxWidth: maxWidth
            )
            shape = .text(
                str,
                frame: frame,
                containerOrigin: CGPoint(x: InkText.inset.width, y: InkText.inset.height)
            )
        }

        return InkMark(
            shape: shape,
            color: rgba.nsColor,
            sizeLevel: level,
            group: group,
            expiresAt: expiresAt,
            fadeDuration: fadeDuration
        )
    }
}

public struct InkBatchDocument: Codable, Equatable, Sendable {
    public var marks: [InkMarkSpec]
    public var group: String?
    public var replace: Bool?
    public var display: DisplaySelector?
    public var units: CoordinateUnits?
    public var duration: TimeInterval?

    public init(
        marks: [InkMarkSpec],
        group: String? = nil,
        replace: Bool? = nil,
        display: DisplaySelector? = nil,
        units: CoordinateUnits? = nil,
        duration: TimeInterval? = nil
    ) {
        self.marks = marks
        self.group = group
        self.replace = replace
        self.display = display
        self.units = units
        self.duration = duration
    }

    public static func decode(from data: Data) throws -> InkBatchDocument {
        let decoder = JSONDecoder()
        if let array = try? decoder.decode([InkMarkSpec].self, from: data) {
            return InkBatchDocument(marks: array)
        }
        return try decoder.decode(InkBatchDocument.self, from: data)
    }
}

public struct InkShowPayload: Codable, Equatable, Sendable {
    public var marks: [InkMarkSpec]
    public var replace: Bool
    public var group: String?
    public var display: DisplaySelector
    public var units: CoordinateUnits
    public var duration: TimeInterval?

    public init(
        marks: [InkMarkSpec],
        replace: Bool = false,
        group: String? = nil,
        display: DisplaySelector = .main,
        units: CoordinateUnits = .pt,
        duration: TimeInterval? = nil
    ) {
        self.marks = marks
        self.replace = replace
        self.group = group
        self.display = display
        self.units = units
        self.duration = duration
    }
}

public struct InkClearPayload: Codable, Equatable, Sendable {
    public var group: String?

    public init(group: String? = nil) {
        self.group = group
    }
}

public enum InkIPCRequest: Codable, Equatable, Sendable {
    case show(InkShowPayload)
    case clear(InkClearPayload)

    private enum CodingKeys: String, CodingKey {
        case command, show, clear
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let command = try container.decode(String.self, forKey: .command)
        switch command {
        case "show":
            self = .show(try container.decode(InkShowPayload.self, forKey: .show))
        case "clear":
            let payload = try container.decodeIfPresent(InkClearPayload.self, forKey: .clear)
                ?? InkClearPayload()
            self = .clear(payload)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .command,
                in: container,
                debugDescription: "Unknown IPC command '\(command)'"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .show(let payload):
            try container.encode("show", forKey: .command)
            try container.encode(payload, forKey: .show)
        case .clear(let payload):
            try container.encode("clear", forKey: .command)
            try container.encode(payload, forKey: .clear)
        }
    }
}

public struct InkIPCResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var count: Int?
    public var error: String?

    public init(ok: Bool, count: Int? = nil, error: String? = nil) {
        self.ok = ok
        self.count = count
        self.error = error
    }
}
