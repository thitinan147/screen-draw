import AppKit
import Carbon.HIToolbox
import Testing
@testable import InkCore

@Suite("InkCore Tests")
struct InkCoreTests {

    // MARK: - 6-Color Palette

    @Test("6-color palette includes black and valid highlighter alpha")
    func sixColorPaletteIncludesBlack() throws {
        #expect(InkPalette.colors.count == 6)
        let black = try #require(InkPalette.colors[5].usingColorSpace(.sRGB))
        #expect(abs(black.redComponent - 0) < 0.001)
        #expect(abs(black.greenComponent - 0) < 0.001)
        #expect(abs(black.blueComponent - 0) < 0.001)
        #expect(abs(black.alphaComponent - 1) < 0.001)
        #expect(InkPalette.isDark(InkPalette.colors[5]))
        #expect(InkPalette.isLight(InkPalette.colors[1])) // Yellow
        #expect(InkPalette.isLight(InkPalette.colors[4])) // White
        #expect(InkPalette.highlighterAlpha >= 0.32)
        #expect(InkPalette.highlighterAlpha <= 0.38)
    }

    // MARK: - Unified Size Ladder & Arrow Scaling

    @Test("Size ladder is strictly monotonic and clamped")
    func sizeLadderMonotonicAndClamped() {
        #expect(InkSizeLadder.presets.count >= 5)
        #expect(InkSizeLadder.defaultPreset.strokeWidth == 4)
        #expect(InkSizeLadder.defaultPreset.fontSize == 24)

        for index in 1..<InkSizeLadder.presets.count {
            let prev = InkSizeLadder.presets[index - 1]
            let curr = InkSizeLadder.presets[index]
            #expect(curr.strokeWidth > prev.strokeWidth)
            #expect(curr.highlighterWidth > prev.highlighterWidth)
            #expect(curr.fontSize > prev.fontSize)
            #expect(curr.badgeRadius > prev.badgeRadius)
        }

        #expect(InkSizeLadder.clamped(-5) == 0)
        #expect(InkSizeLadder.clamped(999) == InkSizeLadder.presets.count - 1)
        #expect(InkSizeLadder.stepDown(from: 0) == 0)
        #expect(
            InkSizeLadder.stepUp(from: InkSizeLadder.presets.count - 1)
                == InkSizeLadder.presets.count - 1
        )
    }

    @Test("Arrow head scales proportionally with strokeWidth")
    func arrowHeadScalesWithStrokeWidth() {
        let small = InkPath.arrowHeadLength(strokeWidth: 2, pathLength: 200)
        let medium = InkPath.arrowHeadLength(strokeWidth: 4, pathLength: 200)
        let large = InkPath.arrowHeadLength(strokeWidth: 9, pathLength: 200)

        #expect(abs(medium - 18) < 0.001)
        #expect(small < medium)
        #expect(medium < large)

        let shortHead = InkPath.arrowHeadLength(strokeWidth: 9, pathLength: 20)
        #expect(abs(shortHead - 20 * 0.42) < 0.001)

        let thinBounds = InkPath.arrow(
            from: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 100, y: 0),
            strokeWidth: 2
        ).bounds
        let thickBounds = InkPath.arrow(
            from: CGPoint(x: 0, y: 0),
            to: CGPoint(x: 100, y: 0),
            strokeWidth: 9
        ).bounds
        #expect(thickBounds.height > thinBounds.height)
    }

    // MARK: - InkBoard UUID Undo & Auto-Fade Expiry

    @Test("UUID undo remains safe after Auto-Fade removes expired marks")
    func uuidUndoSafeAfterAutoFadeExpiry() {
        let board = InkBoard()
        let display: CGDirectDisplayID = 1
        let t0 = Date(timeIntervalSince1970: 1_000)

        let markA = InkMark(
            shape: .pen([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)]),
            color: InkPalette.colors[0],
            expiresAt: t0.addingTimeInterval(InkFade.totalDuration)
        )
        let markB = InkMark(
            shape: .box(CGRect(x: 20, y: 20, width: 40, height: 30)),
            color: InkPalette.colors[1],
            expiresAt: nil
        )
        let markC = InkMark(
            shape: .highlighter([CGPoint(x: 5, y: 5), CGPoint(x: 50, y: 5)]),
            color: InkPalette.colors[2],
            expiresAt: t0.addingTimeInterval(InkFade.totalDuration)
        )

        board.add(markA, on: display)
        board.add(markB, on: display)
        board.add(markC, on: display)
        #expect(board.marks(on: display).count == 3)

        // Hold phase: solid opacity = 1, not fading, not expired.
        let duringHold = t0.addingTimeInterval(2.4)
        #expect(abs(markA.opacity(at: duringHold) - 1) < 0.001)
        #expect(!markA.isFading(at: duringHold))
        #expect(!markA.isExpired(at: duringHold))

        // Halfway through 0.5s fade window (2.75s): opacity = 0.5.
        let midFade = t0.addingTimeInterval(2.75)
        #expect(abs(markA.opacity(at: midFade) - 0.5) < 0.01)
        #expect(markA.isFading(at: midFade))
        #expect(board.fadingDirtyRects(at: midFade)[display]?.count == 2)

        // After expiry: prune removes A and C, leaving permanent mark B.
        let afterExpiry = t0.addingTimeInterval(3.1)
        let pruned = board.pruneExpired(at: afterExpiry)
        #expect(pruned[display]?.count == 2)
        #expect(board.marks(on: display).map(\.id) == [markB.id])

        // Undo removes mark B safely by UUID, skipping expired C.
        let undone = board.undoRemoving()
        #expect(undone?.display == display)
        #expect(undone?.mark.id == markB.id)
        #expect(board.marks(on: display).isEmpty)

        // Further undo returns nil safely.
        #expect(board.undoRemoving() == nil)
    }

    @Test("Auto-Fade on-demand timer sleeps during hold and stops when idle")
    func autoFadeOnDemandTimerSchedule() throws {
        let board = InkBoard()
        let display: CGDirectDisplayID = 1
        let t0 = Date(timeIntervalSince1970: 2_000)

        // Empty board -> no timer.
        #expect(board.nextFadeTickDelay(at: t0) == nil)

        // Permanent mark only -> no timer.
        board.add(
            InkMark(shape: .redact(CGRect(x: 0, y: 0, width: 40, height: 20)), color: InkPalette.colors[5]),
            on: display
        )
        #expect(board.nextFadeTickDelay(at: t0) == nil)

        // Expiring mark -> sleeps during hold period until fade starts.
        let expiring = InkMark(
            shape: .pen([CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)]),
            color: InkPalette.colors[0],
            expiresAt: t0.addingTimeInterval(3.0)
        )
        board.add(expiring, on: display)

        let holdDelay = try #require(board.nextFadeTickDelay(at: t0.addingTimeInterval(0.5)))
        #expect(abs(holdDelay - 2.0) < 0.05)

        // Inside fade window -> ~30fps tick interval.
        let fadeDelay = try #require(board.nextFadeTickDelay(at: t0.addingTimeInterval(2.6)))
        #expect(abs(fadeDelay - InkFade.frameInterval) < 0.001)

        // Once expired and pruned -> no timer again.
        _ = board.pruneExpired(at: t0.addingTimeInterval(3.1))
        #expect(board.nextFadeTickDelay(at: t0.addingTimeInterval(3.1)) == nil)
    }

    @Test("Group removal keeps remaining marks and undo consistent")
    func groupRemovalAndUndoSafety() {
        let board = InkBoard()
        let display: CGDirectDisplayID = 1

        let g1 = InkMark(shape: .box(CGRect(x: 0, y: 0, width: 10, height: 10)), color: InkPalette.colors[0], group: "demo")
        let keep = InkMark(shape: .box(CGRect(x: 20, y: 20, width: 10, height: 10)), color: InkPalette.colors[1])
        let g2 = InkMark(shape: .box(CGRect(x: 40, y: 40, width: 10, height: 10)), color: InkPalette.colors[2], group: "demo")

        board.add(g1, on: display)
        board.add(keep, on: display)
        board.add(g2, on: display)

        let removed = board.removeGroup("demo")
        #expect(removed[display]?.count == 2)
        #expect(board.marks(on: display).map(\.id) == [keep.id])

        #expect(board.undoRemoving()?.mark.id == keep.id)
        #expect(board.undoRemoving() == nil)
    }

    // MARK: - Badge Numbering

    @Test("Badge numbering does not skip after undo and resets to 1 after clear")
    func badgeNumberingAfterUndoAndClear() {
        let board = InkBoard()
        let d1: CGDirectDisplayID = 1
        let d2: CGDirectDisplayID = 2

        #expect(board.nextBadgeNumber() == 1)

        board.add(
            InkMark(shape: .badge(number: board.nextBadgeNumber(), center: CGPoint(x: 10, y: 10)), color: InkPalette.colors[0]),
            on: d1
        )
        #expect(board.nextBadgeNumber() == 2)

        board.add(
            InkMark(shape: .badge(number: board.nextBadgeNumber(), center: CGPoint(x: 40, y: 40)), color: InkPalette.colors[0]),
            on: d2
        )
        #expect(board.nextBadgeNumber() == 3)

        // Interleaved non-badge mark does not advance badge count.
        board.add(
            InkMark(shape: .redact(CGRect(x: 0, y: 0, width: 30, height: 20)), color: InkPalette.colors[5]),
            on: d1
        )
        #expect(board.nextBadgeNumber() == 3)

        board.add(
            InkMark(shape: .badge(number: board.nextBadgeNumber(), center: CGPoint(x: 80, y: 80)), color: InkPalette.colors[0]),
            on: d1
        )
        #expect(board.nextBadgeNumber() == 4)

        // Undo badge 3 -> next badge is 3 (no skipped number).
        board.undo()
        #expect(board.nextBadgeNumber() == 3)

        // Undo redact -> still 3.
        board.undo()
        #expect(board.nextBadgeNumber() == 3)

        // Undo badge 2 -> next badge is 2.
        board.undo()
        #expect(board.nextBadgeNumber() == 2)

        // Clear resets back to 1.
        board.removeAll()
        #expect(board.nextBadgeNumber() == 1)
    }

    // MARK: - Menu Bar 3-State Resolution

    @Test("Menu bar status resolves all 3 states and SF Symbols exist")
    func menuBarThreeStatesAndSymbols() {
        #expect(MenuBarStatus.resolve(isDrawing: false, hasMarks: false) == .idle)
        #expect(MenuBarStatus.resolve(isDrawing: true, hasMarks: false) == .drawing)
        #expect(MenuBarStatus.resolve(isDrawing: true, hasMarks: true) == .drawing)
        #expect(MenuBarStatus.resolve(isDrawing: false, hasMarks: true) == .inkVisible)

        #expect(NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: nil) != nil)
        #expect(NSImage(systemSymbolName: "pencil.circle.fill", accessibilityDescription: nil) != nil)
        #expect(NSImage(systemSymbolName: "pencil.circle", accessibilityDescription: nil) != nil)
    }

    // MARK: - InkText Sizing & InkTextBox Shrink/Grow

    @Test("InkText sizing scales with fontSize and stays inside canvas bounds")
    func inkTextSizingScalesAndStaysInBounds() {
        var previousHeight: CGFloat = 0
        for preset in InkSizeLadder.presets {
            let height = InkText.boxHeight(for: preset.fontSize)
            #expect(height > previousHeight)
            previousHeight = height
        }

        let canvas = CGRect(x: 0, y: 0, width: 800, height: 600)
        let edgeFrame = InkText.boxFrame(
            topLeft: CGPoint(x: 790, y: 10),
            canvasBounds: canvas,
            fontSize: InkSizeLadder.defaultPreset.fontSize
        )
        #expect(edgeFrame.minX >= canvas.minX)
        #expect(edgeFrame.maxX <= canvas.maxX)
        #expect(edgeFrame.minY >= canvas.minY)
        #expect(edgeFrame.maxY <= canvas.maxY)

        // Pill background adapts to dark vs light text colors.
        let redPill = InkText.pillColor(for: InkPalette.colors[0])
        let blackPill = InkText.pillColor(for: InkPalette.colors[5])
        #expect(InkPalette.isDark(redPill))
        #expect(InkPalette.isLight(blackPill))
    }

    @Test("InkTextBox shrinks width and height when fontSize decreases")
    @MainActor
    func inkTextBoxShrinksWhenFontSizeDecreases() {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let topLeft = CGPoint(x: 100, y: 600)
        let largeLevel = InkSizeLadder.presets.count - 1
        let largeFontSize = InkSizeLadder.preset(for: largeLevel).fontSize
        let initialFrame = InkText.boxFrame(
            topLeft: topLeft,
            canvasBounds: parent.bounds,
            fontSize: largeFontSize
        )

        let box = InkTextBox(
            frame: initialFrame,
            color: InkPalette.colors[0],
            sizeLevel: largeLevel
        )
        parent.addSubview(box)
        box.string = "ทดสอบข้อความภาษาไทย ปี้ที่ผู้ ScreenDraw"
        box.fitWidth()

        let largeWidth = box.frame.width
        let largeHeight = box.frame.height
        let pinnedTop = box.frame.maxY
        let pinnedLeft = box.frame.minX

        // Decrease font size to smallest preset -> box must shrink both width and height.
        box.applySizeLevel(0)

        #expect(box.frame.width < largeWidth)
        #expect(box.frame.height < largeHeight)
        #expect(abs(box.frame.maxY - pinnedTop) < 0.5)
        #expect(abs(box.frame.minX - pinnedLeft) < 0.5)

        // Live color change updates inkColor and pill background.
        box.applyColor(InkPalette.colors[5])
        #expect(box.inkColor == InkPalette.colors[5])
        #expect(InkPalette.isLight(box.backgroundColor))
    }

    @Test("InkText.draw renders Thai text on crisp pill without crashing")
    @MainActor
    func inkTextDrawRendersWithoutShadowAndHandlesThaiText() throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 300,
            pixelsHigh: 100,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        let frame = NSRect(x: 10, y: 20, width: 260, height: InkText.boxHeight(for: 24))
        InkText.draw(
            "ปี้ที่ผู้ ทดสอบ 123",
            frame: frame,
            containerOrigin: CGPoint(x: InkText.inset.width, y: InkText.inset.height),
            color: InkPalette.colors[4],
            fontSize: 24,
            opacity: 1
        )

        let sample = try #require(rep.colorAt(x: 20, y: 50))
        #expect(sample.alphaComponent > 0.1)
    }

    @Test("InkTextBox live shortcuts use physical keyCodes and leave plain digits alone")
    @MainActor
    func inkTextBoxLiveShortcutsUsePhysicalKeyCodes() throws {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 600))
        let box = InkTextBox(
            frame: InkText.boxFrame(topLeft: CGPoint(x: 50, y: 400), canvasBounds: parent.bounds, fontSize: 24),
            color: InkPalette.colors[0],
            sizeLevel: InkSizeLadder.defaultLevel
        )
        parent.addSubview(box)
        box.string = "สวัสดี 123"
        box.fitWidth()

        var notifiedColor: Int?
        var notifiedSize: Int?
        box.onColorChange = { notifiedColor = $0 }
        box.onSizeLevelChange = { notifiedSize = $0 }

        // Plain '6' (no Command) must NOT be intercepted so typing digits/Thai works normally.
        let plainSix = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 1,
            windowNumber: 0,
            context: nil,
            characters: "ุ",
            charactersIgnoringModifiers: "6",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_6)
        ))
        #expect(!box.handleLiveShortcut(plainSix))
        #expect(notifiedColor == nil)

        // ⌘6 (even under Thai layout characters) switches live to Black (index 5).
        let cmdSix = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 2,
            windowNumber: 0,
            context: nil,
            characters: "ุ",
            charactersIgnoringModifiers: "ุ",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_6)
        ))
        #expect(box.handleLiveShortcut(cmdSix))
        #expect(notifiedColor == 5)
        #expect(box.inkColor == InkPalette.colors[5])

        // ⌘] increases size, ⌘[ decreases size.
        let cmdRightBracket = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 3,
            windowNumber: 0,
            context: nil,
            characters: "ล",
            charactersIgnoringModifiers: "ล",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_RightBracket)
        ))
        #expect(box.handleLiveShortcut(cmdRightBracket))
        #expect(notifiedSize == InkSizeLadder.defaultLevel + 1)
        #expect(box.sizeLevel == InkSizeLadder.defaultLevel + 1)

        let cmdLeftBracket = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 4,
            windowNumber: 0,
            context: nil,
            characters: "บ",
            charactersIgnoringModifiers: "บ",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_LeftBracket)
        ))
        #expect(box.handleLiveShortcut(cmdLeftBracket))
        #expect(notifiedSize == InkSizeLadder.defaultLevel)
        #expect(box.sizeLevel == InkSizeLadder.defaultLevel)
    }
}
