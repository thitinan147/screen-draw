import AppKit
import Carbon.HIToolbox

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
        draft = Draft(tool: session.tool, color: session.color, origin: point, points: [point])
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
        for mark in session.marks(on: displayID) {
            if case .text(let string, let frame, let containerOrigin) = mark.shape {
                InkText.draw(string, frame: frame, containerOrigin: containerOrigin, color: mark.color)
            } else {
                paint(mark.shape, color: mark.color)
            }
        }
        if let draft, let shape = previewShape(for: draft) {
            paint(shape, color: draft.color)
        }
    }

    override func keyDown(with event: NSEvent) {
        if editor != nil { return }
        _ = handleKey(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While the box is first responder, command keys (⌘Z undo, ⌘A, ⌘V)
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
            guard event.keyCode == UInt16(kVK_ANSI_Z), !flags.contains(.shift) else { return false }
            lastHandledTimestamp = event.timestamp
            session.undo()
            return true
        }
        if flags.contains(.control) || flags.contains(.option) { return false }
        switch Int(event.keyCode) {
        case kVK_Escape:
            lastHandledTimestamp = event.timestamp
            session.exitAndClear()
        case kVK_ANSI_F:
            session.tool = .freehand
        case kVK_ANSI_A:
            session.tool = .arrow
        case kVK_ANSI_R:
            session.tool = .rectangle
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
        case .freehand:
            if !finishing, let last = draft.points.last, InkPath.distance(last, point) < 0.4 {
                return
            }
            draft.points.append(point)
        case .arrow, .rectangle:
            if draft.points.count < 2 {
                draft.points.append(point)
            } else {
                draft.points[draft.points.count - 1] = point
            }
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
            session.add(InkMark(shape: .pen(draft.points), color: draft.color), on: displayID)
        case .arrow:
            guard draft.points.count >= 2, let end = draft.points.last else { return }
            guard InkPath.distance(draft.origin, end) >= 2 else { return }
            session.add(InkMark(shape: .arrow(from: draft.origin, to: end), color: draft.color), on: displayID)
        case .rectangle:
            guard draft.points.count >= 2, let end = draft.points.last else { return }
            let rect = InkPath.box(from: draft.origin, to: end)
            guard rect.width >= 2 || rect.height >= 2 else { return }
            session.add(InkMark(shape: .box(rect), color: draft.color), on: displayID)
        case .text:
            return
        }
    }

    private func previewShape(for draft: Draft) -> InkShape? {
        switch draft.tool {
        case .freehand:
            return draft.points.isEmpty ? nil : .pen(draft.points)
        case .arrow:
            guard draft.points.count >= 2, let end = draft.points.last else { return nil }
            return .arrow(from: draft.origin, to: end)
        case .rectangle:
            guard draft.points.count >= 2, let end = draft.points.last else { return nil }
            return .box(InkPath.box(from: draft.origin, to: end))
        case .text:
            return nil
        }
    }

    private func paint(_ shape: InkShape, color: NSColor) {
        let path = shape.bezierPath()
        guard !path.isEmpty else { return }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = InkPalette.width + 1.5
        NSColor.black.withAlphaComponent(0.55).setStroke()
        path.stroke()
        path.lineWidth = InkPalette.width
        color.setStroke()
        path.stroke()
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func beginEditor(at point: CGPoint) {
        guard let session else { return }
        let color = session.color
        let box = InkTextBox(frame: InkText.boxFrame(topLeft: point, canvasBounds: bounds), color: color)
        box.onCommit = { [weak self] in
            self?.commitEditor()
        }
        box.onCancel = { [weak self] in
            self?.discardEditor()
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
        let keep = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        teardown(editor)
        guard keep else { return }
        session?.add(
            InkMark(
                shape: .text(text, frame: frame, containerOrigin: containerOrigin),
                color: color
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
    var origin: CGPoint
    var points: [CGPoint]
}
