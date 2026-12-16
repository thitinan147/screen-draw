import AppKit

/// One borderless panel per display, above normal windows, still able to take keys while drawing.
final class OverlayPanel: NSPanel {
    init(screen: NSScreen, canvas: OverlayCanvas) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        contentView = canvas
        // Keep a panel on a display whose origin is not on the main screen.
        setFrame(screen.frame, display: false)
    }

    required init?(coder: NSCoder) { return nil }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
