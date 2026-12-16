import AppKit

/// Shared font and box geometry so the editor and the committed mark line up.
enum InkText {
    static let fontSize: CGFloat = 24
    static let inset = NSSize(width: 6, height: 4)
    /// Extra room above the line so Thai vowels and tone marks are not clipped.
    static let extraLeading: CGFloat = 6

    static var font: NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    static func contentHeight() -> CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: font) + extraLeading)
    }

    static func boxHeight() -> CGFloat {
        contentHeight() + inset.height * 2
    }

    /// Click is the top-left of the box. The box stays inside the canvas.
    static func boxFrame(topLeft: CGPoint, canvasBounds: CGRect) -> NSRect {
        let height = boxHeight()
        let right = canvasBounds.maxX - 4
        let left = canvasBounds.minX
        var width = min(200, max(64, right - left))
        var x = topLeft.x
        if right - x < width {
            x = max(left, right - width)
        }
        width = min(width, max(1, right - x))
        var y = topLeft.y - height
        if y < canvasBounds.minY {
            y = canvasBounds.minY
        }
        let bottomLimit = canvasBounds.maxY - height
        if y > bottomLimit {
            y = max(canvasBounds.minY, bottomLimit)
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func containerSize(forBox frame: NSRect) -> NSSize {
        NSSize(width: 100_000, height: max(1, frame.height - inset.height * 2))
    }

    /// Draws in the canvas, which is not flipped. The text view is flipped, so the
    /// context is flipped around the top of `frame` and glyphs start at `containerOrigin`.
    static func draw(
        _ string: String,
        frame: NSRect,
        containerOrigin: CGPoint,
        color: NSColor
    ) {
        guard !string.isEmpty else { return }
        let storage = NSTextStorage(attributedString: NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: color,
            ]
        ))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: containerSize(forBox: frame))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let range = layout.glyphRange(for: container)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
        shadow.set()
        let transform = NSAffineTransform()
        transform.translateX(by: frame.minX, yBy: frame.maxY)
        transform.scaleX(by: 1, yBy: -1)
        transform.concat()
        layout.drawGlyphs(forGlyphRange: range, at: containerOrigin)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// One live text box. It is the first responder so the Thai IME's marked text works.
final class InkTextBox: NSTextView, NSTextViewDelegate {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    let inkColor: NSColor

    init(frame: NSRect, color: NSColor) {
        let container = NSTextContainer(size: InkText.containerSize(forBox: frame))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        inkColor = color
        super.init(frame: frame, textContainer: container)
        // init(frame:textContainer:) turns width tracking back on and wraps to the box.
        // Keep one non-wrapping line so the committed glyphs stay where they were typed.
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        textContainer?.containerSize = InkText.containerSize(forBox: frame)
        delegate = self
        let font = InkText.font
        self.font = font
        textColor = color
        insertionPointColor = color
        typingAttributes = [
            .font: font,
            .foregroundColor: color,
        ]
        drawsBackground = true
        backgroundColor = NSColor.black.withAlphaComponent(0.55)
        isRichText = false
        isEditable = true
        isSelectable = true
        allowsUndo = true
        usesFontPanel = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        textContainerInset = InkText.inset
        isHorizontallyResizable = false
        isVerticallyResizable = false
        focusRingType = .none
    }

    required init?(coder: NSCoder) { return nil }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    func textDidChange(_ notification: Notification) {
        fitWidth()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(insertNewline(_:))
            || commandSelector == #selector(insertNewlineIgnoringFieldEditor(_:)) {
            // Enter that confirms marked text (IME) must not commit the annotation.
            if hasMarkedText() { return false }
            let commit = onCommit
            DispatchQueue.main.async { commit?() }
            return true
        }
        if commandSelector == #selector(cancelOperation(_:)) {
            let cancel = onCancel
            DispatchQueue.main.async { cancel?() }
            return true
        }
        return false
    }

    /// Grows toward the right edge so a long line stays visible. Does not shrink.
    private func fitWidth() {
        guard let layout = layoutManager, let container = textContainer, let parent = superview else { return }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let needed = ceil(used.width) + InkText.inset.width * 2 + 12
        let maxWidth = max(1, parent.bounds.maxX - frame.minX - 4)
        let width = min(max(frame.width, needed), maxWidth)
        guard abs(width - frame.width) > 0.5 else { return }
        setFrameSize(NSSize(width: width, height: frame.height))
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = InkText.containerSize(forBox: frame)
    }
}
