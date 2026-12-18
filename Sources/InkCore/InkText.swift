import AppKit
import Carbon.HIToolbox

/// Shared font, pill, and box geometry so the editor and the committed mark line up.
public enum InkText {
    public static let defaultFontSize: CGFloat = InkSizeLadder.defaultPreset.fontSize
    public static let inset = NSSize(width: 8, height: 4)
    /// Wide and tall enough that one line is never rejected for height.
    /// A short container drops the whole line when Thai marks or a fallback
    /// font make the line fragment taller than the system font's line height.
    public static let containerSize = NSSize(width: 100_000, height: 100_000)

    /// Extra room above the line so stacked Thai vowels and tone marks are not clipped.
    public static func extraLeading(for fontSize: CGFloat = defaultFontSize) -> CGFloat {
        max(6, ceil(fontSize * 0.25))
    }

    public static func font(for fontSize: CGFloat = defaultFontSize) -> NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    public static func contentHeight(for fontSize: CGFloat = defaultFontSize) -> CGFloat {
        let font = font(for: fontSize)
        let line = NSLayoutManager().defaultLineHeight(for: font)
        return ceil(max(line, stackedMarkHeight(for: font)) + extraLeading(for: fontSize))
    }

    /// Line fragment for stacked Thai vowels and tone marks (ปี้ ที่ ผู้).
    private static func stackedMarkHeight(for font: NSFont) -> CGFloat {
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

    public static func boxHeight(for fontSize: CGFloat = defaultFontSize) -> CGFloat {
        contentHeight(for: fontSize) + inset.height * 2
    }

    public static func minBoxWidth(for fontSize: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let preferred = max(64, ceil(fontSize * 4))
        return max(1, min(preferred, maxWidth))
    }

    public static func cornerRadius(for height: CGFloat) -> CGFloat {
        min(8, max(4, floor(height * 0.24)))
    }

    /// Dark translucent pill for light/colored text; light translucent pill for black text.
    public static func pillColor(for textColor: NSColor, opacity: CGFloat = 1) -> NSColor {
        if InkPalette.isDark(textColor) {
            return NSColor.white.withAlphaComponent(0.88 * opacity)
        }
        return NSColor.black.withAlphaComponent(0.72 * opacity)
    }

    public static func pillBorderColor(for textColor: NSColor, opacity: CGFloat = 1) -> NSColor {
        if InkPalette.isDark(textColor) {
            return NSColor.black.withAlphaComponent(0.18 * opacity)
        }
        return NSColor.white.withAlphaComponent(0.14 * opacity)
    }

    /// Click is the top-left of the box. The box stays inside the canvas.
    public static func boxFrame(
        topLeft: CGPoint,
        canvasBounds: CGRect,
        fontSize: CGFloat = defaultFontSize
    ) -> NSRect {
        let height = boxHeight(for: fontSize)
        let right = canvasBounds.maxX - 4
        let left = canvasBounds.minX
        let available = max(1, right - left)
        let preferred = max(64, ceil(fontSize * 6))
        var width = min(preferred, max(64, available))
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

    public static func fittedFrame(
        for string: String,
        topLeft: CGPoint,
        canvasBounds: CGRect,
        fontSize: CGFloat = defaultFontSize,
        maxWidth: CGFloat? = nil
    ) -> NSRect {
        let storage = NSTextStorage(attributedString: NSAttributedString(
            string: string,
            attributes: [.font: font(for: fontSize)]
        ))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: containerSize)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)

        let right = canvasBounds.maxX - 4
        let left = canvasBounds.minX
        let availableTotal = max(1, right - left)
        let neededWidth = ceil(used.width) + inset.width * 2 + 4
        let cappedWidth = maxWidth.map { min(neededWidth, max(1, $0)) } ?? neededWidth
        var width = min(max(inset.width * 2 + 8, cappedWidth), availableTotal)
        var x = topLeft.x
        if right - x < width {
            x = max(left, right - width)
        }
        width = min(width, max(1, right - x))

        let baseHeight = boxHeight(for: fontSize)
        let neededHeight = max(baseHeight, ceil(used.height) + inset.height * 2)
        let height = min(neededHeight, max(1, canvasBounds.height))
        var y = topLeft.y - height
        if y < canvasBounds.minY {
            y = canvasBounds.minY
        }
        let maxYOrigin = canvasBounds.maxY - height
        if y > maxYOrigin {
            y = max(canvasBounds.minY, maxYOrigin)
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Computes the tight pill rect around rendered glyphs in canvas coordinates.
    public static func pillRect(
        usedRect: NSRect,
        frame: NSRect
    ) -> NSRect {
        let pillWidth = min(
            frame.width,
            max(ceil(usedRect.width) + inset.width * 2, inset.width * 2 + 8)
        )
        let pillHeight = max(frame.height, ceil(usedRect.height) + inset.height * 2)
        return NSRect(
            x: frame.minX,
            y: frame.maxY - pillHeight,
            width: pillWidth,
            height: pillHeight
        )
    }

    /// Draws in the canvas, which is not flipped. Uses a crisp translucent pill background
    /// instead of a blurred shadow so Thai vowels and tone marks stay legible and never blur together.
    public static func draw(
        _ string: String,
        frame: NSRect,
        containerOrigin: CGPoint,
        color: NSColor,
        fontSize: CGFloat = defaultFontSize,
        opacity: CGFloat = 1
    ) {
        guard !string.isEmpty, opacity > 0 else { return }
        let glyphColor = color.withAlphaComponent(color.alphaComponent * opacity)
        let storage = NSTextStorage(attributedString: NSAttributedString(
            string: string,
            attributes: [
                .font: font(for: fontSize),
                .foregroundColor: glyphColor,
            ]
        ))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: containerSize)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let range = layout.glyphRange(for: container)
        let used = layout.usedRect(for: container)
        let pill = pillRect(usedRect: used, frame: frame)
        let radius = cornerRadius(for: pill.height)

        guard let saved = NSGraphicsContext.current else { return }
        let cgContext = saved.cgContext
        cgContext.saveGState()
        defer {
            NSGraphicsContext.current = saved
            cgContext.restoreGState()
        }

        let pillPath = NSBezierPath(roundedRect: pill, xRadius: radius, yRadius: radius)
        pillColor(for: color, opacity: opacity).setFill()
        pillPath.fill()

        let borderRect = pill.insetBy(dx: 0.5, dy: 0.5)
        if borderRect.width > 1, borderRect.height > 1 {
            let borderPath = NSBezierPath(
                roundedRect: borderRect,
                xRadius: max(0, radius - 0.5),
                yRadius: max(0, radius - 0.5)
            )
            borderPath.lineWidth = 1
            pillBorderColor(for: color, opacity: opacity).setStroke()
            borderPath.stroke()
        }

        pillPath.addClip()
        cgContext.translateBy(x: frame.minX, y: frame.maxY)
        cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cgContext, flipped: true)
        layout.drawGlyphs(forGlyphRange: range, at: containerOrigin)
    }
}

/// One live text box. It is the first responder so the Thai IME's marked text works.
public final class InkTextBox: NSTextView, NSTextViewDelegate {
    public var onCommit: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onColorChange: ((Int) -> Void)?
    public var onSizeLevelChange: ((Int) -> Void)?

    public private(set) var inkColor: NSColor
    public private(set) var sizeLevel: Int

    public init(
        frame: NSRect,
        color: NSColor,
        sizeLevel: Int = InkSizeLadder.defaultLevel
    ) {
        let clampedLevel = InkSizeLadder.clamped(sizeLevel)
        let container = NSTextContainer(size: InkText.containerSize)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        self.inkColor = color
        self.sizeLevel = clampedLevel
        super.init(frame: frame, textContainer: container)
        // init(frame:textContainer:) turns width tracking back on and wraps to the box.
        // Keep one non-wrapping line so the committed glyphs stay where they were typed.
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        textContainer?.size = InkText.containerSize
        delegate = self
        let font = InkText.font(for: InkSizeLadder.preset(for: clampedLevel).fontSize)
        self.font = font
        textColor = color
        insertionPointColor = color
        typingAttributes = [
            .font: font,
            .foregroundColor: color,
        ]
        drawsBackground = true
        backgroundColor = InkText.pillColor(for: color)
        wantsLayer = true
        updateCornerRadius()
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

    public required init?(coder: NSCoder) { return nil }

    public override var acceptsFirstResponder: Bool { true }
    public override var isOpaque: Bool { false }

    public func applyColor(_ color: NSColor) {
        inkColor = color
        textColor = color
        insertionPointColor = color
        backgroundColor = InkText.pillColor(for: color)
        typingAttributes[.foregroundColor] = color
        if let storage = textStorage, storage.length > 0 {
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: color, range: fullRange)
            storage.endEditing()
        }
        needsDisplay = true
    }

    public func applySizeLevel(_ level: Int) {
        let clamped = InkSizeLadder.clamped(level)
        sizeLevel = clamped
        let newFont = InkText.font(for: InkSizeLadder.preset(for: clamped).fontSize)
        font = newFont
        typingAttributes[.font] = newFont
        if let storage = textStorage, storage.length > 0 {
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.font, value: newFont, range: fullRange)
            storage.endEditing()
        }
        fitWidth()
        needsDisplay = true
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window == nil || window?.firstResponder === self {
            if handleLiveShortcut(event) {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Physical keyCode handling for ⌘1–⌘6 (color) and ⌘[ / ⌘] (size) while editing text,
    /// avoiding collisions with plain digits 1–6 and Thai IME marked text.
    @discardableResult
    public func handleLiveShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command),
              !flags.contains(.control),
              !flags.contains(.option),
              !flags.contains(.shift)
        else {
            return false
        }
        switch Int(event.keyCode) {
        case kVK_ANSI_1:
            selectColor(0)
        case kVK_ANSI_2:
            selectColor(1)
        case kVK_ANSI_3:
            selectColor(2)
        case kVK_ANSI_4:
            selectColor(3)
        case kVK_ANSI_5:
            selectColor(4)
        case kVK_ANSI_6:
            selectColor(5)
        case kVK_ANSI_LeftBracket:
            let next = InkSizeLadder.stepDown(from: sizeLevel)
            applySizeLevel(next)
            onSizeLevelChange?(next)
        case kVK_ANSI_RightBracket:
            let next = InkSizeLadder.stepUp(from: sizeLevel)
            applySizeLevel(next)
            onSizeLevelChange?(next)
        default:
            return false
        }
        return true
    }

    private func selectColor(_ index: Int) {
        guard InkPalette.colors.indices.contains(index) else { return }
        applyColor(InkPalette.colors[index])
        onColorChange?(index)
    }

    public func textDidChange(_ notification: Notification) {
        fitWidth()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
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

    /// Grows or shrinks horizontally and vertically to match the text and font size,
    /// pinned at top-left (`frame.minX`, `frame.maxY`) and clamped inside `superview`.
    public func fitWidth() {
        guard let layout = layoutManager, let container = textContainer, let parent = superview else { return }
        if container.size != InkText.containerSize {
            container.size = InkText.containerSize
        }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let fontSize = InkSizeLadder.preset(for: sizeLevel).fontSize
        let maxWidth = max(1, parent.bounds.maxX - frame.minX - 4)
        let minWidth = InkText.minBoxWidth(for: fontSize, maxWidth: maxWidth)
        let neededWidth = ceil(used.width) + InkText.inset.width * 2 + 12
        let width = min(max(minWidth, neededWidth), maxWidth)

        let top = frame.maxY
        let maxHeight = max(1, top - parent.bounds.minY)
        let baseHeight = InkText.boxHeight(for: fontSize)
        let neededHeight = max(baseHeight, ceil(used.height) + InkText.inset.height * 2)
        let height = min(neededHeight, maxHeight)

        guard abs(width - frame.width) > 0.5 || abs(height - frame.height) > 0.5 else { return }
        frame = NSRect(x: frame.minX, y: top - height, width: width, height: height)
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        textContainer?.size = InkText.containerSize
        updateCornerRadius()
    }

    private func updateCornerRadius() {
        layer?.cornerRadius = InkText.cornerRadius(for: frame.height)
        layer?.masksToBounds = true
    }
}
