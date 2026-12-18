import AppKit
import Carbon.HIToolbox
import InkCore

/// Mouse and keys for a single display. Points stay in this view, whose origin is the bottom left.
final class OverlayCanvas: NSView {
    let displayID: CGDirectDisplayID
    private weak var session: DrawSession?
    private var draft: Draft?
    private var editor: InkTextBox?
    private var lastHandledTimestamp: TimeInterval = -1

    var isEditingText: Bool { editor != nil }

    init(displayID: CGDirectDisplayID, session: DrawSession) {
        self.displayID = displayID
        self.session = session
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { return nil }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let cursor: NSCursor = session?.tool == .text ? .iBeam : .crosshair
        addCursorRect(bounds, cursor: cursor)
    }

    func cancelDraft() {
        let hadStroke = draft != nil
        draft = nil
        let hadText = editor != nil
        discardEditor()
        if hadStroke || hadText {
            needsDisplay = true
        }
    }

    /// Saves a non-empty box before panels are torn down. Empty text is dropped.
    func commitOpenText() {
        commitEditor()
    }

    override func mouseDown(with event: NSEvent) {
        guard event.buttonNumber == 0, let session, session.isDrawing else { return }
        let point = location(of: event)
        // A click outside an open box only confirms it, on every display.
        // The next click places a new one, same as Enter then click.
        if session.hasOpenText {
            session.commitTextEditing()
            if session.tool == .text { return }
        } else if session.tool == .text {
            beginEditor(at: point)
            return
        }
        window?.makeKey()
        window?.makeFirstResponder(self)
        let badgeNumber = session.tool == .badge ? session.nextBadgeNumber() : nil
        draft = Draft(
            tool: session.tool,
            color: session.color,
            sizeLevel: session.sizeLevel,
            origin: point,
            points: [point],
            badgeNumber: badgeNumber
        )
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard draft != nil else { return }
        extendDraft(to: location(of: event), finishing: false)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard draft != nil else { return }
        extendDraft(to: location(of: event), finishing: true)
        let finished = draft
        draft = nil
        if let finished {
            commit(finished)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let session else { return }
        let now = Date()
        for mark in session.marks(on: displayID) {
            let opacity = mark.opacity(at: now)
            guard opacity > 0 else { continue }
            guard mark.boundingRect.intersects(dirtyRect) else { continue }
            render(
                mark.shape,
                color: mark.color,
                preset: mark.sizePreset,
                opacity: opacity,
                isPreview: false
            )
        }
        if let draft, let shape = previewShape(for: draft) {
            render(
                shape,
                color: draft.color,
                preset: InkSizeLadder.preset(for: draft.sizeLevel),
                opacity: 1,
                isPreview: true
            )
        }
    }

    override func keyDown(with event: NSEvent) {
        if editor != nil { return }
        _ = handleKey(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While the box is first responder, command keys (⌘1–⌘6, ⌘[/⌘], ⌘Z, ⌘A, ⌘V)
        // belong to it. NSView walks subviews; do not handle them here.
        if editor != nil {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        return handleKey(event)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard editor == nil, let session, session.isDrawing else { return false }
        if event.timestamp == lastHandledTimestamp { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            guard !flags.contains(.control), !flags.contains(.option), !flags.contains(.shift) else {
                return false
            }
            switch Int(event.keyCode) {
            case kVK_ANSI_Z:
                session.undo()
            case kVK_ANSI_F:
                session.toggleAutoFade()
            case kVK_ANSI_1:
                session.selectColor(0)
            case kVK_ANSI_2:
                session.selectColor(1)
            case kVK_ANSI_3:
                session.selectColor(2)
            case kVK_ANSI_4:
                session.selectColor(3)
            case kVK_ANSI_5:
                session.selectColor(4)
            case kVK_ANSI_6:
                session.selectColor(5)
            case kVK_ANSI_LeftBracket:
                session.decreaseSize()
            case kVK_ANSI_RightBracket:
                session.increaseSize()
            default:
                return false
            }
            lastHandledTimestamp = event.timestamp
            return true
        }
        if flags.contains(.control) || flags.contains(.option) { return false }
        switch Int(event.keyCode) {
        case kVK_Escape:
            lastHandledTimestamp = event.timestamp
            session.exitAndClear()
        case kVK_ANSI_F:
            session.tool = .freehand
        case kVK_ANSI_H:
            session.tool = .highlighter
        case kVK_ANSI_A:
            session.tool = .arrow
        case kVK_ANSI_R:
            session.tool = .rectangle
        case kVK_ANSI_X:
            session.tool = .redact
        case kVK_ANSI_N:
            session.tool = .badge
        case kVK_ANSI_T:
            session.tool = .text
        case kVK_ANSI_1:
            session.selectColor(0)
        case kVK_ANSI_2:
            session.selectColor(1)
        case kVK_ANSI_3:
            session.selectColor(2)
        case kVK_ANSI_4:
            session.selectColor(3)
        case kVK_ANSI_5:
            session.selectColor(4)
        case kVK_ANSI_6:
            session.selectColor(5)
        case kVK_ANSI_LeftBracket:
            session.decreaseSize()
        case kVK_ANSI_RightBracket:
            session.increaseSize()
        default:
            return false
        }
        lastHandledTimestamp = event.timestamp
        window?.invalidateCursorRects(for: self)
        return true
    }

    private func extendDraft(to point: CGPoint, finishing: Bool) {
        guard var draft else { return }
        switch draft.tool {
        case .freehand, .highlighter:
            if !finishing, let last = draft.points.last, InkPath.distance(last, point) < 0.4 {
                return
            }
            draft.points.append(point)
        case .arrow, .rectangle, .redact:
            if draft.points.count < 2 {
                draft.points.append(point)
            } else {
                draft.points[draft.points.count - 1] = point
            }
        case .badge:
            draft.points = [point]
        case .text:
            return
        }
        self.draft = draft
    }

    private func commit(_ draft: Draft) {
        guard let session else { return }
        switch draft.tool {
        case .freehand:
            guard !draft.points.isEmpty else { return }
            session.add(
                InkMark(shape: .pen(draft.points), color: draft.color, sizeLevel: draft.sizeLevel),
                on: displayID
            )
        case .highlighter:
            guard !draft.points.isEmpty else { return }
            session.add(
                InkMark(shape: .highlighter(draft.points), color: draft.color, sizeLevel: draft.sizeLevel),
                on: displayID
            )
        case .arrow:
            guard draft.points.count >= 2, let end = draft.points.last else { return }
            guard InkPath.distance(draft.origin, end) >= 2 else { return }
            session.add(
                InkMark(
                    shape: .arrow(from: draft.origin, to: end),
                    color: draft.color,
                    sizeLevel: draft.sizeLevel
                ),
                on: displayID
            )
        case .rectangle:
            guard draft.points.count >= 2, let end = draft.points.last else { return }
            let rect = InkPath.box(from: draft.origin, to: end)
            guard rect.width >= 2 || rect.height >= 2 else { return }
            session.add(
                InkMark(shape: .box(rect), color: draft.color, sizeLevel: draft.sizeLevel),
                on: displayID
            )
        case .redact:
            guard draft.points.count >= 2, let end = draft.points.last else { return }
            let rect = InkPath.box(from: draft.origin, to: end)
            guard rect.width >= 2 || rect.height >= 2 else { return }
            session.add(
                InkMark(shape: .redact(rect), color: draft.color, sizeLevel: draft.sizeLevel),
                on: displayID
            )
        case .badge:
            let center = draft.points.last ?? draft.origin
            let number = draft.badgeNumber ?? session.nextBadgeNumber()
            session.add(
                InkMark(
                    shape: .badge(number: number, center: center),
                    color: draft.color,
                    sizeLevel: draft.sizeLevel
                ),
                on: displayID
            )
        case .text:
            return
        }
    }

    private func previewShape(for draft: Draft) -> InkShape? {
        switch draft.tool {
        case .freehand:
            return draft.points.isEmpty ? nil : .pen(draft.points)
        case .highlighter:
            return draft.points.isEmpty ? nil : .highlighter(draft.points)
        case .arrow:
            guard draft.points.count >= 2, let end = draft.points.last else { return nil }
            return .arrow(from: draft.origin, to: end)
        case .rectangle:
            guard draft.points.count >= 2, let end = draft.points.last else { return nil }
            return .box(InkPath.box(from: draft.origin, to: end))
        case .redact:
            guard draft.points.count >= 2, let end = draft.points.last else { return nil }
            return .redact(InkPath.box(from: draft.origin, to: end))
        case .badge:
            guard let center = draft.points.last, let number = draft.badgeNumber else { return nil }
            return .badge(number: number, center: center)
        case .text:
            return nil
        }
    }

    private func render(
        _ shape: InkShape,
        color: NSColor,
        preset: InkSizePreset,
        opacity: CGFloat,
        isPreview: Bool
    ) {
        switch shape {
        case .pen, .arrow, .box:
            drawStroke(shape, color: color, width: preset.strokeWidth, opacity: opacity)
        case .highlighter(let points):
            drawHighlighter(points, color: color, width: preset.highlighterWidth, opacity: opacity)
        case .redact(let rect):
            drawRedact(rect, color: color, opacity: opacity, showOutline: isPreview)
        case .badge(let number, let center):
            drawBadge(number: number, center: center, color: color, radius: preset.badgeRadius, opacity: opacity)
        case .text(let string, let frame, let containerOrigin):
            InkText.draw(
                string,
                frame: frame,
                containerOrigin: containerOrigin,
                color: color,
                fontSize: preset.fontSize,
                opacity: opacity
            )
        }
    }

    private func drawStroke(_ shape: InkShape, color: NSColor, width: CGFloat, opacity: CGFloat) {
        let path = shape.bezierPath(strokeWidth: width)
        guard !path.isEmpty else { return }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let halo = InkPalette.haloColor(for: color)
        path.lineWidth = width + 1.5
        halo.withAlphaComponent(halo.alphaComponent * opacity).setStroke()
        path.stroke()
        path.lineWidth = width
        color.withAlphaComponent(color.alphaComponent * opacity).setStroke()
        path.stroke()
    }

    private func drawHighlighter(_ points: [CGPoint], color: NSColor, width: CGFloat, opacity: CGFloat) {
        let path = InkPath.pen(points)
        guard !path.isEmpty else { return }
        guard let cgContext = NSGraphicsContext.current?.cgContext else { return }
        cgContext.saveGState()
        defer { cgContext.restoreGState() }
        cgContext.setBlendMode(.normal)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = width
        color.withAlphaComponent(InkPalette.highlighterAlpha * opacity).setStroke()
        path.stroke()
    }

    private func drawRedact(_ rect: CGRect, color: NSColor, opacity: CGFloat, showOutline: Bool) {
        let standardized = rect.standardized
        guard !standardized.isEmpty else { return }
        let path = NSBezierPath(rect: standardized)
        color.withAlphaComponent(color.alphaComponent * opacity).setFill()
        path.fill()
        if showOutline {
            let outline = InkPalette.isDark(color)
                ? NSColor.white.withAlphaComponent(0.65)
                : NSColor.black.withAlphaComponent(0.45)
            path.lineWidth = 1
            outline.setStroke()
            path.stroke()
        }
    }

    private func drawBadge(
        number: Int,
        center: CGPoint,
        color: NSColor,
        radius: CGFloat,
        opacity: CGFloat
    ) {
        let rect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let circle = NSBezierPath(ovalIn: rect)
        color.withAlphaComponent(color.alphaComponent * opacity).setFill()
        circle.fill()

        let borderColor = InkPalette.badgeBorderColor(for: color)
        circle.lineWidth = max(1.5, radius * 0.11)
        borderColor.withAlphaComponent(borderColor.alphaComponent * opacity).setStroke()
        circle.stroke()

        let text = "\(number)"
        let fontSize = text.count >= 3 ? radius * 0.85 : radius * 1.15
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        let textColor = InkPalette.badgeTextColor(for: color).withAlphaComponent(opacity)
        let attributed = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
            ]
        )
        let size = attributed.size()
        let origin = CGPoint(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2
        )
        attributed.draw(at: origin)
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func beginEditor(at point: CGPoint) {
        guard let session else { return }
        let color = session.color
        let sizeLevel = session.sizeLevel
        let fontSize = InkSizeLadder.preset(for: sizeLevel).fontSize
        let box = InkTextBox(
            frame: InkText.boxFrame(topLeft: point, canvasBounds: bounds, fontSize: fontSize),
            color: color,
            sizeLevel: sizeLevel
        )
        box.onCommit = { [weak self] in
            self?.commitEditor()
        }
        box.onCancel = { [weak self] in
            self?.discardEditor()
        }
        box.onColorChange = { [weak self] index in
            self?.session?.selectColor(index)
        }
        box.onSizeLevelChange = { [weak self] level in
            self?.session?.setSizeLevel(level)
        }
        addSubview(box)
        editor = box
        window?.makeKey()
        if window?.makeFirstResponder(box) != true {
            NSLog("ScreenDraw: text field did not become first responder")
        }
    }

    private func commitEditor() {
        guard let editor else { return }
        if editor.hasMarkedText() {
            editor.unmarkText()
        }
        let text = editor.string
        let frame = editor.frame
        let containerOrigin = editor.textContainerOrigin
        let color = editor.inkColor
        let sizeLevel = editor.sizeLevel
        let keep = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        teardown(editor)
        guard keep else { return }
        session?.add(
            InkMark(
                shape: .text(text, frame: frame, containerOrigin: containerOrigin),
                color: color,
                sizeLevel: sizeLevel
            ),
            on: displayID
        )
    }

    private func discardEditor() {
        guard let editor else { return }
        teardown(editor)
    }

    private func teardown(_ box: InkTextBox) {
        box.onCommit = nil
        box.onCancel = nil
        box.onColorChange = nil
        box.onSizeLevelChange = nil
        box.delegate = nil
        if window?.firstResponder === box {
            window?.makeFirstResponder(self)
        }
        box.removeFromSuperview()
        if editor === box {
            editor = nil
        }
    }
}

private struct Draft {
    var tool: DrawTool
    var color: NSColor
    var sizeLevel: Int
    var origin: CGPoint
    var points: [CGPoint]
    var badgeNumber: Int?
}
