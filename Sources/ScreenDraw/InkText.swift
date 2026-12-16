import AppKit

/// Shared font and box geometry so the editor and the committed mark line up.
enum InkText {
    static let fontSize: CGFloat = 24
    static let inset = NSSize(width: 6, height: 4)
    /// Extra room above the line so Thai vowels and tone marks are not clipped.
    static let extraLeading: CGFloat = 6
    /// Wide and tall enough that one line is never rejected for height.
    /// A short container drops the whole line when Thai marks or a fallback
    /// font make the line fragment taller than the system font's line height.
    static let containerSize = NSSize(width: 100_000, height: 100_000)

    static var font: NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    static func contentHeight() -> CGFloat {
        let line = NSLayoutManager().defaultLineHeight(for: font)
        return ceil(max(line, stackedMarkHeight()) + extraLeading)
    }

    /// Line fragment for stacked Thai vowels and tone marks (ปี้ ที่ ผู้).
    private static func stackedMarkHeight() -> CGFloat {
        let storage = NSTextStorage(attributedString: NSAttributedString(
            string: "ปี้ที่ผู้",
            attributes: [.font: font]
        ))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: containerSize)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let height = layout.usedRect(for: container).height
        guard height > 0, height < 400 else { return 0 }
        return height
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

    /// Draws in the canvas, which is not flipped. The text view is flipped, so the
    /// CTM is flipped around the top of `frame` and the graphics context is marked
    /// flipped. `drawGlyphs` reads `isFlipped` for the text matrix; a CTM flip alone
    /// paints the committed text upside down.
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
        let container = NSTextContainer(size: containerSize)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let range = layout.glyphRange(for: container)

        guard let saved = NSGraphicsContext.current else { return }
        let cgContext = saved.cgContext
        cgContext.saveGState()
        defer {
            NSGraphicsContext.current = saved
            cgContext.restoreGState()
        }
        NSBezierPath(rect: frame).addClip()
        let shadow = NSShadow()
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
        shadow.set()
        cgContext.translateBy(x: frame.minX, y: frame.maxY)
        cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cgContext, flipped: true)
        layout.drawGlyphs(forGlyphRange: range, at: containerOrigin)
    }
}

/// One live text box. It is the first responder so the Thai IME's marked text works.
final class InkTextBox: NSTextView, NSTextViewDelegate {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    let inkColor: NSColor

    init(frame: NSRect, color: NSColor) {
        let container = NSTextContainer(size: InkText.containerSize)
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
        textContainer?.size = InkText.containerSize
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

    /// Grows toward the right edge, and downward when marks are taller than the
    /// box, so vowels and tone marks stay inside the clip. Does not shrink.
    private func fitWidth() {
        guard let layout = layoutManager, let container = textContainer, let parent = superview else { return }
        if container.size != InkText.containerSize {
            container.size = InkText.containerSize
        }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let neededWidth = ceil(used.width) + InkText.inset.width * 2 + 12
        let maxWidth = max(1, parent.bounds.maxX - frame.minX - 4)
        let width = min(max(frame.width, neededWidth), maxWidth)
        let neededHeight = ceil(used.height) + InkText.inset.height * 2
        let top = frame.maxY
        let maxHeight = max(1, top - parent.bounds.minY)
        let height = min(max(frame.height, neededHeight), maxHeight)
        guard abs(width - frame.width) > 0.5 || abs(height - frame.height) > 0.5 else { return }
        setFrame(NSRect(x: frame.minX, y: top - height, width: width, height: height))
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        textContainer?.size = InkText.containerSize
    }
}
