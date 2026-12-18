import AppKit

/// Keys 1...6 (and ⌘1...⌘6). A contrasting halo in the canvas keeps every color visible.
public enum InkPalette {
    public static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // 1: Red
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), // 2: Yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // 3: Green
        NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1), // 4: Blue
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // 5: White
        NSColor(srgbRed: 0.00, green: 0.00, blue: 0.00, alpha: 1), // 6: Black
    ]

    public static let highlighterAlpha: CGFloat = 0.35

    /// Relative luminance in sRGB [0, 1].
    public static func luminance(of color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * rgb.redComponent
            + 0.7152 * rgb.greenComponent
            + 0.0722 * rgb.blueComponent
    }

    public static func isDark(_ color: NSColor) -> Bool {
        luminance(of: color) < 0.15
    }

    public static func isLight(_ color: NSColor) -> Bool {
        luminance(of: color) > 0.70
    }

    public static func haloColor(for color: NSColor) -> NSColor {
        isDark(color)
            ? NSColor.white.withAlphaComponent(0.55)
            : NSColor.black.withAlphaComponent(0.55)
    }

    public static func badgeTextColor(for color: NSColor) -> NSColor {
        isLight(color) ? .black : .white
    }

    public static func badgeBorderColor(for color: NSColor) -> NSColor {
        isLight(color)
            ? NSColor.black.withAlphaComponent(0.45)
            : NSColor.white.withAlphaComponent(0.85)
    }
}

/// Unified sizing across all tools for a given size level.
public struct InkSizePreset: Equatable, Sendable {
    public let strokeWidth: CGFloat
    public let highlighterWidth: CGFloat
    public let fontSize: CGFloat
    public let badgeRadius: CGFloat

    public init(
        strokeWidth: CGFloat,
        highlighterWidth: CGFloat,
        fontSize: CGFloat,
        badgeRadius: CGFloat
    ) {
        self.strokeWidth = strokeWidth
        self.highlighterWidth = highlighterWidth
        self.fontSize = fontSize
        self.badgeRadius = badgeRadius
    }
}

/// Shared size preset ladder stepped by `[` / `]` and `⌘[` / `⌘]`.
public enum InkSizeLadder {
    public static let presets: [InkSizePreset] = [
        InkSizePreset(strokeWidth: 2, highlighterWidth: 12, fontSize: 16, badgeRadius: 11),
        InkSizePreset(strokeWidth: 3, highlighterWidth: 16, fontSize: 20, badgeRadius: 13),
        InkSizePreset(strokeWidth: 4, highlighterWidth: 20, fontSize: 24, badgeRadius: 15),
        InkSizePreset(strokeWidth: 6, highlighterWidth: 28, fontSize: 32, badgeRadius: 18),
        InkSizePreset(strokeWidth: 9, highlighterWidth: 38, fontSize: 44, badgeRadius: 22),
    ]

    public static let defaultLevel: Int = 2

    public static var defaultPreset: InkSizePreset {
        presets[defaultLevel]
    }

    public static func clamped(_ level: Int) -> Int {
        min(max(level, 0), presets.count - 1)
    }

    public static func preset(for level: Int) -> InkSizePreset {
        presets[clamped(level)]
    }

    public static func stepUp(from level: Int) -> Int {
        clamped(level + 1)
    }

    public static func stepDown(from level: Int) -> Int {
        clamped(level - 1)
    }
}

/// Auto-Fade timing constants (~2.5s solid + ~0.5s fade out).
public enum InkFade {
    public static let holdDuration: TimeInterval = 2.5
    public static let fadeDuration: TimeInterval = 0.5
    public static let totalDuration: TimeInterval = holdDuration + fadeDuration
    public static let frameInterval: TimeInterval = 1.0 / 30.0
}

public enum DrawTool: Equatable, Sendable {
    case freehand
    case highlighter
    case arrow
    case rectangle
    case redact
    case badge
    case text
}

/// Three distinct states for the menu bar icon.
public enum MenuBarStatus: Equatable, Sendable {
    /// Click-through with an empty screen.
    case idle
    /// Actively capturing mouse and keyboard input to draw.
    case drawing
    /// Click-through, while marks remain visible on screen.
    case inkVisible

    public static func resolve(isDrawing: Bool, hasMarks: Bool) -> MenuBarStatus {
        if isDrawing { return .drawing }
        return hasMarks ? .inkVisible : .idle
    }
}

public struct InkMark {
    public let id: UUID
    public var shape: InkShape
    public var color: NSColor
    public var sizeLevel: Int
    public var group: String?
    public var expiresAt: Date?
    public var fadeDuration: TimeInterval

    public init(
        id: UUID = UUID(),
        shape: InkShape,
        color: NSColor,
        sizeLevel: Int = InkSizeLadder.defaultLevel,
        group: String? = nil,
        expiresAt: Date? = nil,
        fadeDuration: TimeInterval = InkFade.fadeDuration
    ) {
        self.id = id
        self.shape = shape
        self.color = color
        self.sizeLevel = InkSizeLadder.clamped(sizeLevel)
        self.group = group
        self.expiresAt = expiresAt
        self.fadeDuration = max(0, fadeDuration)
    }

    public var sizePreset: InkSizePreset {
        InkSizeLadder.preset(for: sizeLevel)
    }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }

    public func isFading(at now: Date) -> Bool {
        guard let expiresAt, fadeDuration > 0 else { return false }
        let remaining = expiresAt.timeIntervalSince(now)
        return remaining > 0 && remaining <= fadeDuration
    }

    /// Opacity multiplier in [0, 1] for rendering at `now`.
    public func opacity(at now: Date) -> CGFloat {
        guard let expiresAt else { return 1 }
        let remaining = expiresAt.timeIntervalSince(now)
        if remaining <= 0 { return 0 }
        guard fadeDuration > 0, remaining < fadeDuration else { return 1 }
        return CGFloat(remaining / fadeDuration)
    }

    public var boundingRect: CGRect {
        shape.boundingRect(preset: sizePreset)
    }
}

public enum InkShape {
    case pen([CGPoint])
    case highlighter([CGPoint])
    case arrow(from: CGPoint, to: CGPoint)
    case box(CGRect)
    case redact(CGRect)
    case badge(number: Int, center: CGPoint)
    /// `frame` is the text box in canvas coordinates. `containerOrigin` is the
    /// text container's origin inside that box (the same point NSTextView used).
    case text(String, frame: CGRect, containerOrigin: CGPoint)

    public func bezierPath(strokeWidth: CGFloat = InkSizeLadder.defaultPreset.strokeWidth) -> NSBezierPath {
        switch self {
        case .pen(let points), .highlighter(let points):
            return InkPath.pen(points)
        case .arrow(let from, let to):
            return InkPath.arrow(from: from, to: to, strokeWidth: strokeWidth)
        case .box(let rect), .redact(let rect):
            return NSBezierPath(rect: rect)
        case .badge, .text:
            return NSBezierPath()
        }
    }

    public func boundingRect(preset: InkSizePreset) -> CGRect {
        switch self {
        case .pen(let points):
            let pad = preset.strokeWidth / 2 + 4
            return InkPath.pointsBounds(points).insetBy(dx: -pad, dy: -pad)
        case .highlighter(let points):
            let pad = preset.highlighterWidth / 2 + 4
            return InkPath.pointsBounds(points).insetBy(dx: -pad, dy: -pad)
        case .arrow(let from, let to):
            let pad = preset.strokeWidth / 2 + 4
            return InkPath.arrow(from: from, to: to, strokeWidth: preset.strokeWidth)
                .bounds
                .insetBy(dx: -pad, dy: -pad)
        case .box(let rect):
            let pad = preset.strokeWidth / 2 + 4
            return rect.standardized.insetBy(dx: -pad, dy: -pad)
        case .redact(let rect):
            return rect.standardized.insetBy(dx: -2, dy: -2)
        case .badge(_, let center):
            let r = preset.badgeRadius + 4
            return CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        case .text(_, let frame, _):
            return frame.standardized.insetBy(dx: -4, dy: -4)
        }
    }
}

public enum InkPath {
    public static let spacing: CGFloat = 4

    public static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    public static func box(from: CGPoint, to: CGPoint) -> CGRect {
        CGRect(
            x: min(from.x, to.x),
            y: min(from.y, to.y),
            width: abs(to.x - from.x),
            height: abs(to.y - from.y)
        )
    }

    public static func pointsBounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for point in points.dropFirst() {
            if point.x < minX { minX = point.x }
            if point.x > maxX { maxX = point.x }
            if point.y < minY { minY = point.y }
            if point.y > maxY { maxY = point.y }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Walks the raw polyline and emits a point every `spacing` points,
    /// then keeps the real endpoint so the stroke finishes under the cursor.
    public static func resample(_ points: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard let first = points.first else { return [] }
        guard points.count > 1, spacing > 0 else { return points }
        var result = [first]
        var anchor = first
        var debt = spacing
        for point in points.dropFirst() {
            var start = anchor
            var length = distance(start, point)
            if debt <= 0 { debt = spacing }
            while length >= debt, length > 0 {
                let t = debt / length
                let next = CGPoint(
                    x: start.x + (point.x - start.x) * t,
                    y: start.y + (point.y - start.y) * t
                )
                result.append(next)
                start = next
                length -= debt
                debt = spacing
            }
            debt -= length
            anchor = point
        }
        if let last = points.last, let end = result.last, distance(end, last) > 0.01 {
            result.append(last)
        }
        return result
    }

    public static func pen(_ raw: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        let samples = resample(raw, spacing: spacing)
        guard let first = samples.first else { return path }
        if samples.count < 3 {
            path.move(to: first)
            path.line(to: samples.count == 2 ? samples[1] : first)
            return path
        }
        path.move(to: first)
        for index in 1..<(samples.count - 1) {
            let control = samples[index]
            let following = samples[index + 1]
            let mid = CGPoint(
                x: (control.x + following.x) / 2,
                y: (control.y + following.y) / 2
            )
            addQuadratic(path, to: mid, control: control)
        }
        path.line(to: samples[samples.count - 1])
        return path
    }

    /// Arrow head scales smoothly with `strokeWidth` (18pt at default strokeWidth = 4).
    public static func arrowHeadLength(
        strokeWidth: CGFloat,
        pathLength: CGFloat
    ) -> CGFloat {
        let maxHead = 6 + max(1, strokeWidth) * 3
        return min(maxHead, pathLength * 0.42)
    }

    public static func arrow(
        from start: CGPoint,
        to end: CGPoint,
        strokeWidth: CGFloat = InkSizeLadder.defaultPreset.strokeWidth
    ) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return path }
        let head = arrowHeadLength(strokeWidth: strokeWidth, pathLength: length)
        let backX = -dx / length
        let backY = -dy / length
        let wing = CGFloat.pi / 7
        let left = rotated(tip: end, x: backX, y: backY, length: head, angle: wing)
        let right = rotated(tip: end, x: backX, y: backY, length: head, angle: -wing)
        path.move(to: left)
        path.line(to: end)
        path.line(to: right)
        return path
    }

    /// NSBezierPath has cubic curves only. A quadratic (start, control, end)
    /// becomes a cubic whose controls sit two-thirds of the way from each end toward `control`.
    private static func addQuadratic(_ path: NSBezierPath, to end: CGPoint, control: CGPoint) {
        let start = path.currentPoint
        let c1 = CGPoint(
            x: start.x + (2.0 / 3.0) * (control.x - start.x),
            y: start.y + (2.0 / 3.0) * (control.y - start.y)
        )
        let c2 = CGPoint(
            x: end.x + (2.0 / 3.0) * (control.x - end.x),
            y: end.y + (2.0 / 3.0) * (control.y - end.y)
        )
        path.curve(to: end, controlPoint1: c1, controlPoint2: c2)
    }

    private static func rotated(
        tip: CGPoint,
        x: CGFloat,
        y: CGFloat,
        length: CGFloat,
        angle: CGFloat
    ) -> CGPoint {
        let cosA = cos(angle)
        let sinA = sin(angle)
        let rx = x * cosA - y * sinA
        let ry = x * sinA + y * cosA
        return CGPoint(x: tip.x + length * rx, y: tip.y + length * ry)
    }
}

/// Marks stay keyed by display so a screen-parameter rebuild can hang the same ink on the new panel.
public final class InkBoard {
    private struct HistoryEntry {
        let display: CGDirectDisplayID
        let id: UUID
    }

    private var marks: [CGDirectDisplayID: [InkMark]] = [:]
    private var history: [HistoryEntry] = []

    public init() {}

    public var hasMarks: Bool {
        marks.values.contains { !$0.isEmpty }
    }

    public var hasExpiringMarks: Bool {
        marks.values.contains { list in
            list.contains { $0.expiresAt != nil }
        }
    }

    public func marks(on display: CGDirectDisplayID) -> [InkMark] {
        marks[display] ?? []
    }

    public func add(_ mark: InkMark, on display: CGDirectDisplayID) {
        marks[display, default: []].append(mark)
        history.append(HistoryEntry(display: display, id: mark.id))
    }

    /// Removes the most recent still-present mark by UUID, skipping entries already removed
    /// by Auto-Fade or group replacement.
    @discardableResult
    public func undoRemoving() -> (display: CGDirectDisplayID, mark: InkMark)? {
        while let entry = history.popLast() {
            guard var list = marks[entry.display],
                  let index = list.lastIndex(where: { $0.id == entry.id })
            else {
                continue
            }
            let removed = list.remove(at: index)
            if list.isEmpty {
                marks.removeValue(forKey: entry.display)
            } else {
                marks[entry.display] = list
            }
            return (entry.display, removed)
        }
        return nil
    }

    @discardableResult
    public func undo() -> CGDirectDisplayID? {
        undoRemoving()?.display
    }

    /// Removes all marks belonging to `group` across all displays (foundation for CLI `--group`/`--replace`).
    @discardableResult
    public func removeGroup(_ group: String) -> [CGDirectDisplayID: [InkMark]] {
        var removedByDisplay: [CGDirectDisplayID: [InkMark]] = [:]
        var removedIDs = Set<UUID>()
        for (display, list) in marks {
            var kept: [InkMark] = []
            var removed: [InkMark] = []
            for mark in list {
                if mark.group == group {
                    removed.append(mark)
                    removedIDs.insert(mark.id)
                } else {
                    kept.append(mark)
                }
            }
            if !removed.isEmpty {
                removedByDisplay[display] = removed
                if kept.isEmpty {
                    marks.removeValue(forKey: display)
                } else {
                    marks[display] = kept
                }
            }
        }
        if !removedIDs.isEmpty {
            history.removeAll { removedIDs.contains($0.id) }
        }
        return removedByDisplay
    }

    /// Removes all expired marks at `now` and cleans their entries from undo history.
    @discardableResult
    public func pruneExpired(at now: Date = Date()) -> [CGDirectDisplayID: [InkMark]] {
        var removedByDisplay: [CGDirectDisplayID: [InkMark]] = [:]
        var removedIDs = Set<UUID>()
        for (display, list) in marks {
            var kept: [InkMark] = []
            var removed: [InkMark] = []
            for mark in list {
                if mark.isExpired(at: now) {
                    removed.append(mark)
                    removedIDs.insert(mark.id)
                } else {
                    kept.append(mark)
                }
            }
            if !removed.isEmpty {
                removedByDisplay[display] = removed
                if kept.isEmpty {
                    marks.removeValue(forKey: display)
                } else {
                    marks[display] = kept
                }
            }
        }
        if !removedIDs.isEmpty {
            history.removeAll { removedIDs.contains($0.id) }
        }
        return removedByDisplay
    }

    /// Bounding rects of marks currently fading (opacity < 1 and > 0) per display.
    public func fadingDirtyRects(at now: Date = Date()) -> [CGDirectDisplayID: [CGRect]] {
        var rectsByDisplay: [CGDirectDisplayID: [CGRect]] = [:]
        for (display, list) in marks {
            let rects = list.compactMap { mark -> CGRect? in
                mark.isFading(at: now) ? mark.boundingRect : nil
            }
            if !rects.isEmpty {
                rectsByDisplay[display] = rects
            }
        }
        return rectsByDisplay
    }

    /// Delay until the next timer wake-up needed for Auto-Fade, or `nil` when idle.
    /// Runs at ~30fps only while at least one mark is actively fading; otherwise sleeps
    /// until the earliest mark enters its fade window.
    public func nextFadeTickDelay(at now: Date = Date()) -> TimeInterval? {
        var earliestWake: Date?
        for list in marks.values {
            for mark in list {
                guard let expiresAt = mark.expiresAt else { continue }
                let fadeStart = expiresAt.addingTimeInterval(-mark.fadeDuration)
                if now >= fadeStart {
                    return InkFade.frameInterval
                }
                if earliestWake == nil || fadeStart < earliestWake! {
                    earliestWake = fadeStart
                }
            }
        }
        guard let earliestWake else { return nil }
        return max(InkFade.frameInterval, earliestWake.timeIntervalSince(now))
    }

    /// Next badge number = (max existing badge number across all displays) + 1.
    /// Starts at 1 when no badges exist, and never skips numbers after Undo or Clear.
    public func nextBadgeNumber() -> Int {
        var maxNumber = 0
        for list in marks.values {
            for mark in list {
                if case .badge(let number, _) = mark.shape, number > maxNumber {
                    maxNumber = number
                }
            }
        }
        return maxNumber + 1
    }

    public func removeAll() {
        marks.removeAll()
        history.removeAll()
    }
}
