import AppKit

/// Keys 1...5. A dark halo in the canvas keeps yellow and white visible.
enum InkPalette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
    ]
    static let width: CGFloat = 4
}

enum DrawTool {
    case freehand
    case arrow
    case rectangle
    case text
}

struct InkMark {
    var shape: InkShape
    var color: NSColor
}

enum InkShape {
    case pen([CGPoint])
    case arrow(from: CGPoint, to: CGPoint)
    case box(CGRect)
    /// `frame` is the text box in canvas coordinates. `containerOrigin` is the
    /// text container's origin inside that box (the same point NSTextView used).
    case text(String, frame: CGRect, containerOrigin: CGPoint)

    func bezierPath() -> NSBezierPath {
        switch self {
        case .pen(let points):
            return InkPath.pen(points)
        case .arrow(let from, let to):
            return InkPath.arrow(from: from, to: to)
        case .box(let rect):
            return NSBezierPath(rect: rect)
        case .text:
            return NSBezierPath()
        }
    }
}

enum InkPath {
    static let spacing: CGFloat = 4

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    static func box(from: CGPoint, to: CGPoint) -> CGRect {
        CGRect(
            x: min(from.x, to.x),
            y: min(from.y, to.y),
            width: abs(to.x - from.x),
            height: abs(to.y - from.y)
        )
    }

    /// Walks the raw polyline and emits a point every `spacing` points,
    /// then keeps the real endpoint so the stroke finishes under the cursor.
    static func resample(_ points: [CGPoint], spacing: CGFloat) -> [CGPoint] {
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

    static func pen(_ raw: [CGPoint]) -> NSBezierPath {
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

    static func arrow(from start: CGPoint, to end: CGPoint) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return path }
        let head = min(CGFloat(18), length * 0.42)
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
final class InkBoard {
    private var marks: [CGDirectDisplayID: [InkMark]] = [:]
    private var history: [CGDirectDisplayID] = []

    func marks(on display: CGDirectDisplayID) -> [InkMark] {
        marks[display] ?? []
    }

    func add(_ mark: InkMark, on display: CGDirectDisplayID) {
        marks[display, default: []].append(mark)
        history.append(display)
    }

    @discardableResult
    func undo() -> CGDirectDisplayID? {
        guard let display = history.popLast() else { return nil }
        guard var list = marks[display], !list.isEmpty else { return display }
        list.removeLast()
        marks[display] = list
        return display
    }

    func removeAll() {
        marks.removeAll()
        history.removeAll()
    }
}
