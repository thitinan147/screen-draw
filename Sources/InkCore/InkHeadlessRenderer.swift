import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum InkHeadlessError: Error, LocalizedError, Equatable {
    case inputNotFound(String)
    case outputOverwritesInput(String)
    case outputIsDirectory(String)
    case unreadableImage(String)
    case contextCreationFailed
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .inputNotFound(let path):
            return "Input image not found: \(path)"
        case .outputOverwritesInput(let path):
            return "Refusing to overwrite input file '\(path)'. Specify a distinct -o <output.png> path."
        case .outputIsDirectory(let path):
            return "Output path is a directory: \(path)"
        case .unreadableImage(let path):
            return "Could not decode image at '\(path)'."
        case .contextCreationFailed:
            return "Failed to create CoreGraphics bitmap context."
        case .writeFailed(let path):
            return "Failed to write annotated PNG to '\(path)'."
        }
    }
}

public enum InkHeadlessRenderer {
    public static func annotate(
        inputURL: URL,
        outputURL: URL,
        specs: [InkMarkSpec],
        units: CoordinateUnits = .px,
        scale: CGFloat = 1.0
    ) throws {
        try validateDistinctPaths(inputURL: inputURL, outputURL: outputURL)
        for spec in specs {
            try spec.validate()
        }

        let sourceImage = try loadCGImage(from: inputURL)
        let annotated = try render(
            onto: sourceImage,
            specs: specs,
            units: units,
            scale: scale
        )
        try writePNG(annotated, to: outputURL)
    }

    public static func validateDistinctPaths(inputURL: URL, outputURL: URL) throws {
        let fm = FileManager.default
        let inputResolved = inputURL.resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: inputResolved.path) else {
            throw InkHeadlessError.inputNotFound(inputURL.path)
        }

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: outputURL.path, isDirectory: &isDir), isDir.boolValue {
            throw InkHeadlessError.outputIsDirectory(outputURL.path)
        }

        let outputResolved = outputURL.resolvingSymlinksInPath().standardizedFileURL
        if inputResolved.path == outputResolved.path {
            throw InkHeadlessError.outputOverwritesInput(inputURL.path)
        }

        var inputStat = stat()
        var outputStat = stat()
        if stat(inputResolved.path, &inputStat) == 0,
           stat(outputResolved.path, &outputStat) == 0,
           inputStat.st_dev == outputStat.st_dev,
           inputStat.st_ino == outputStat.st_ino
        {
            throw InkHeadlessError.outputOverwritesInput(inputURL.path)
        }
    }

    public static func loadCGImage(from url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw InkHeadlessError.unreadableImage(url.path)
        }
        return image
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        if !parent.path.isEmpty {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw InkHeadlessError.writeFailed(url.path)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw InkHeadlessError.writeFailed(url.path)
        }
    }

    public static func render(
        onto baseImage: CGImage,
        specs: [InkMarkSpec],
        units: CoordinateUnits = .px,
        scale: CGFloat = 1.0
    ) throws -> CGImage {
        let width = baseImage.width
        let height = baseImage.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            throw InkHeadlessError.contextCreationFailed
        }

        let canvasSize = CGSize(width: width, height: height)
        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.draw(baseImage, in: CGRect(origin: .zero, size: canvasSize))

        var autoBadgeCursor = 1

        let sizeScale: CGFloat = (units == .pt) ? max(scale, 0.0001) : 1.0

        for spec in specs {
            let rgba = try spec.resolvedRGBA()
            let preset = InkSizeLadder.preset(for: spec.resolvedSizeLevel)
            let strokeWidth = preset.strokeWidth * sizeScale
            let highlighterWidth = preset.highlighterWidth * sizeScale
            let fontSize = preset.fontSize * sizeScale
            let badgeRadius = preset.badgeRadius * sizeScale

            switch spec.type {
            case .freehand:
                let pts = try spec.resolvedPoints().map {
                    InkCoordinates.toImageCGPoint($0, units: units, scale: scale, canvasHeight: canvasSize.height)
                }
                let path = buildSmoothPath(pts)
                drawStrokedPath(path, in: ctx, color: rgba, width: strokeWidth)

            case .highlighter:
                let pts = try spec.resolvedPoints().map {
                    InkCoordinates.toImageCGPoint($0, units: units, scale: scale, canvasHeight: canvasSize.height)
                }
                let path = buildSmoothPath(pts)
                drawHighlighterPath(path, in: ctx, color: rgba, width: highlighterWidth)

            case .arrow:
                let endpoints = try spec.resolvedArrowEndpoints()
                let from = InkCoordinates.toImageCGPoint(
                    endpoints.from,
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                let to = InkCoordinates.toImageCGPoint(
                    endpoints.to,
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                let path = buildArrowPath(from: from, to: to, strokeWidth: strokeWidth)
                drawStrokedPath(path, in: ctx, color: rgba, width: strokeWidth)

            case .rect:
                let rect = InkCoordinates.toImageCGRect(
                    try spec.resolvedRect(),
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                let path = CGPath(rect: rect.standardized, transform: nil)
                drawStrokedPath(path, in: ctx, color: rgba, width: strokeWidth)

            case .redact:
                let rect = InkCoordinates.toImageCGRect(
                    try spec.resolvedRect(),
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                ctx.saveGState()
                ctx.setFillColor(rgba.cgColor)
                ctx.fill(rect.standardized)
                ctx.restoreGState()

            case .badge:
                let center = InkCoordinates.toImageCGPoint(
                    try spec.resolvedBadgeCenter(),
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                let number: Int
                if let explicit = spec.number {
                    number = explicit
                    autoBadgeCursor = max(autoBadgeCursor, explicit + 1)
                } else {
                    number = autoBadgeCursor
                    autoBadgeCursor += 1
                }
                drawBadge(number: number, center: center, radius: badgeRadius, color: rgba, in: ctx)

            case .text:
                let str = try spec.resolvedTextString()
                let topLeft = InkCoordinates.toImageCGPoint(
                    try spec.resolvedTextPosition(),
                    units: units,
                    scale: scale,
                    canvasHeight: canvasSize.height
                )
                drawTextPill(
                    str,
                    topLeft: topLeft,
                    canvasSize: canvasSize,
                    color: rgba,
                    fontSize: fontSize,
                    in: ctx
                )
            }
        }

        guard let output = ctx.makeImage() else {
            throw InkHeadlessError.contextCreationFailed
        }
        return output
    }

    private static func buildSmoothPath(_ raw: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        let samples = InkPath.resample(raw, spacing: InkPath.spacing)
        guard let first = samples.first else { return path }
        if samples.count < 3 {
            path.move(to: first)
            path.addLine(to: samples.count == 2 ? samples[1] : first)
            return path
        }
        path.move(to: first)
        for index in 1..<(samples.count - 1) {
            let control = samples[index]
            let next = samples[index + 1]
            let mid = CGPoint(x: (control.x + next.x) / 2, y: (control.y + next.y) / 2)
            path.addQuadCurve(to: mid, control: control)
        }
        path.addLine(to: samples[samples.count - 1])
        return path
    }

    private static func buildArrowPath(
        from start: CGPoint,
        to end: CGPoint,
        strokeWidth: CGFloat
    ) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return path }
        let head = InkPath.arrowHeadLength(strokeWidth: strokeWidth, pathLength: length)
        let backX = -dx / length
        let backY = -dy / length
        let wing = CGFloat.pi / 7
        let left = rotatePoint(tip: end, x: backX, y: backY, length: head, angle: wing)
        let right = rotatePoint(tip: end, x: backX, y: backY, length: head, angle: -wing)
        path.move(to: left)
        path.addLine(to: end)
        path.addLine(to: right)
        return path
    }

    private static func rotatePoint(
        tip: CGPoint,
        x: CGFloat,
        y: CGFloat,
        length: CGFloat,
        angle: CGFloat
    ) -> CGPoint {
        let c = cos(angle)
        let s = sin(angle)
        return CGPoint(
            x: tip.x + length * (x * c - y * s),
            y: tip.y + length * (x * s + y * c)
        )
    }

    private static func drawStrokedPath(
        _ path: CGPath,
        in ctx: CGContext,
        color: InkRGBA,
        width: CGFloat
    ) {
        guard !path.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let halo = color.isDark
            ? InkRGBA(r: 1, g: 1, b: 1, a: 0.55)
            : InkRGBA(r: 0, g: 0, b: 0, a: 0.55)
        ctx.setLineWidth(width + 1.5)
        ctx.setStrokeColor(halo.cgColor)
        ctx.addPath(path)
        ctx.strokePath()

        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.cgColor)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private static func drawHighlighterPath(
        _ path: CGPath,
        in ctx: CGContext,
        color: InkRGBA,
        width: CGFloat
    ) {
        guard !path.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setBlendMode(.normal)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(color.withAlpha(Double(InkPalette.highlighterAlpha)).cgColor)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private static func drawBadge(
        number: Int,
        center: CGPoint,
        radius: CGFloat,
        color: InkRGBA,
        in ctx: CGContext
    ) {
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )

        ctx.saveGState()
        defer { ctx.restoreGState() }

        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: rect)

        let border = color.isLight
            ? InkRGBA(r: 0, g: 0, b: 0, a: 0.45)
            : InkRGBA(r: 1, g: 1, b: 1, a: 0.85)
        ctx.setStrokeColor(border.cgColor)
        ctx.setLineWidth(max(1.5, radius * 0.11))
        ctx.strokeEllipse(in: rect)

        let label = "\(number)"
        let fontSize = label.count >= 3 ? radius * 0.85 : radius * 1.15
        let baseFont = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let font = CTFontCreateCopyWithSymbolicTraits(
            baseFont,
            fontSize,
            nil,
            .boldTrait,
            .boldTrait
        ) ?? baseFont

        let textColor = color.isLight
            ? InkRGBA(r: 0, g: 0, b: 0, a: 1).cgColor
            : InkRGBA(r: 1, g: 1, b: 1, a: 1).cgColor

        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: textColor,
        ]
        let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
        let line = CTLineCreateWithAttributedString(attrStr)
        let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let drawX = center.x - (glyphBounds.origin.x + glyphBounds.width / 2)
        let drawY = center.y - (glyphBounds.origin.y + glyphBounds.height / 2)

        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)
    }

    private static func drawTextPill(
        _ string: String,
        topLeft: CGPoint,
        canvasSize: CGSize,
        color: InkRGBA,
        fontSize: CGFloat,
        in ctx: CGContext
    ) {
        guard !string.isEmpty else { return }
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)

        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color.cgColor,
        ]

        let rawLines = string.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var ctLines: [(line: CTLine, top: CGFloat, bottom: CGFloat, width: CGFloat, minX: CGFloat)] = []
        let extraTop = max(4, ceil(fontSize * 0.18))
        let extraBottom: CGFloat = 2

        var maxLineWidth: CGFloat = 8
        var totalTextHeight: CGFloat = 0
        let lineGap: CGFloat = max(2, ceil(fontSize * 0.12))

        for (idx, rawLine) in rawLines.enumerated() {
            let displayLine = rawLine.isEmpty ? " " : rawLine
            let attrStr = CFAttributedStringCreate(nil, displayLine as CFString, attrs as CFDictionary)!
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let typoWidth = CGFloat(CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading))
            let glyphBounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)

            let topExtent = max(ascent, glyphBounds.maxY) + extraTop
            let bottomExtent = max(descent, max(0, -glyphBounds.minY)) + extraBottom
            let minX = min(0, glyphBounds.minX)
            let lineWidth = ceil(max(typoWidth, glyphBounds.maxX - minX))

            maxLineWidth = max(maxLineWidth, lineWidth)
            totalTextHeight += ceil(topExtent + bottomExtent)
            if idx > 0 {
                totalTextHeight += lineGap
            }
            ctLines.append((ctLine, topExtent, bottomExtent, lineWidth, minX))
        }

        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let pillWidth = maxLineWidth + padX * 2
        let pillHeight = totalTextHeight + padY * 2

        let maxOriginX = max(0, canvasSize.width - pillWidth)
        let originX = min(max(0, topLeft.x), maxOriginX)
        let desiredOriginY = topLeft.y - pillHeight
        let maxOriginY = max(0, canvasSize.height - pillHeight)
        let originY = min(max(0, desiredOriginY), maxOriginY)
        let pillRect = CGRect(x: originX, y: originY, width: pillWidth, height: pillHeight)
        let radius = min(8, max(4, floor(pillRect.height * 0.24)))

        ctx.saveGState()
        defer { ctx.restoreGState() }

        let pillPath = CGPath(
            roundedRect: pillRect,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil
        )
        let fillRGBA = color.isDark
            ? InkRGBA(r: 1, g: 1, b: 1, a: 0.88)
            : InkRGBA(r: 0, g: 0, b: 0, a: 0.72)
        ctx.setFillColor(fillRGBA.cgColor)
        ctx.addPath(pillPath)
        ctx.fillPath()

        let borderRect = pillRect.insetBy(dx: 0.5, dy: 0.5)
        if borderRect.width > 1, borderRect.height > 1 {
            let borderRadius = max(0, radius - 0.5)
            let borderPath = CGPath(
                roundedRect: borderRect,
                cornerWidth: borderRadius,
                cornerHeight: borderRadius,
                transform: nil
            )
            let borderRGBA = color.isDark
                ? InkRGBA(r: 0, g: 0, b: 0, a: 0.18)
                : InkRGBA(r: 1, g: 1, b: 1, a: 0.14)
            ctx.setStrokeColor(borderRGBA.cgColor)
            ctx.setLineWidth(1)
            ctx.addPath(borderPath)
            ctx.strokePath()
        }

        ctx.addPath(pillPath)
        ctx.clip()
        ctx.textMatrix = .identity

        var cursorTop = pillRect.maxY - padY
        for (idx, item) in ctLines.enumerated() {
            if idx > 0 {
                cursorTop -= lineGap
            }
            let baselineY = cursorTop - item.top
            let baselineX = pillRect.minX + padX - item.minX
            ctx.textPosition = CGPoint(x: baselineX, y: baselineY)
            CTLineDraw(item.line, ctx)
            cursorTop -= ceil(item.top + item.bottom)
        }
    }
}
