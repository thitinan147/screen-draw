import AppKit
import InkCore
import ServiceManagement

final class DrawSession: NSObject, NSMenuDelegate {
    private let board = InkBoard()
    private let hotkey = GlobalHotKey()
    private var ipcServer: InkSocketServer?
    private var panels: [OverlayPanel] = []
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var autoFadeItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var screenObserver: NSObjectProtocol?
    private var fadeTimer: Timer?
    private var started = false
    private var rebuilding = false

    private(set) var isDrawing = false
    var tool: DrawTool = .freehand
    private(set) var colorIndex = 0
    private(set) var sizeLevel = InkSizeLadder.defaultLevel
    private(set) var isAutoFadeEnabled = false

    var color: NSColor {
        InkPalette.colors[colorIndex]
    }

    var sizePreset: InkSizePreset {
        InkSizeLadder.preset(for: sizeLevel)
    }

    var menuBarStatus: MenuBarStatus {
        MenuBarStatus.resolve(isDrawing: isDrawing, hasMarks: board.hasMarks)
    }

    func start() {
        guard !started else { return }
        started = true
        installStatusItem()
        rebuildPanels()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildPanels()
        }
        hotkey.onPress = { [weak self] in
            self?.toggle()
        }
        hotkey.start()
        startIPCServer()
    }

    func stop() {
        ipcServer?.stop()
        ipcServer = nil
        stopFadeTimer()
        hotkey.stop()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    deinit {
        stop()
    }

    func marks(on display: CGDirectDisplayID) -> [InkMark] {
        board.marks(on: display)
    }

    func nextBadgeNumber() -> Int {
        board.nextBadgeNumber()
    }

    func selectColor(_ index: Int) {
        guard InkPalette.colors.indices.contains(index) else { return }
        colorIndex = index
    }

    func setSizeLevel(_ level: Int) {
        sizeLevel = InkSizeLadder.clamped(level)
    }

    func increaseSize() {
        sizeLevel = InkSizeLadder.stepUp(from: sizeLevel)
    }

    func decreaseSize() {
        sizeLevel = InkSizeLadder.stepDown(from: sizeLevel)
    }

    func toggleAutoFade() {
        isAutoFadeEnabled.toggle()
        autoFadeItem?.state = isAutoFadeEnabled ? .on : .off
    }

    var hasOpenText: Bool {
        panels.contains { ($0.contentView as? OverlayCanvas)?.isEditingText == true }
    }

    func commitTextEditing() {
        for panel in panels {
            (panel.contentView as? OverlayCanvas)?.commitOpenText()
        }
    }

    func add(_ mark: InkMark, on display: CGDirectDisplayID) {
        var mark = mark
        if isAutoFadeEnabled && mark.expiresAt == nil {
            mark.expiresAt = Date().addingTimeInterval(InkFade.totalDuration)
            mark.fadeDuration = InkFade.fadeDuration
        }
        board.add(mark, on: display)
        invalidateRects([mark.boundingRect], on: display)
        updateStatusIcon()
        scheduleFadeTimerIfNeeded()
    }

    func undo() {
        guard let removed = board.undoRemoving() else { return }
        invalidateRects([removed.mark.boundingRect], on: removed.display)
        updateStatusIcon()
        scheduleFadeTimerIfNeeded()
    }

    func clear() {
        cancelDrafts()
        stopFadeTimer()
        board.removeAll()
        redraw(nil)
        updateStatusIcon()
    }

    func exitAndClear() {
        clear()
        setDrawing(false)
    }

    func toggle() {
        setDrawing(!isDrawing)
    }

    private func setDrawing(_ on: Bool) {
        guard on != isDrawing else { return }
        if !on {
            cancelDrafts()
        }
        isDrawing = on
        for panel in panels {
            panel.ignoresMouseEvents = !on
            panel.orderFrontRegardless()
        }
        if on {
            if let panel = panelUnderMouse() {
                takeKeys(for: panel)
            }
        } else {
            returnKeys()
        }
        toggleItem?.state = on ? .on : .off
        updateStatusIcon()
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let toggle = menu.addItem(
            withTitle: "Toggle Draw",
            action: #selector(toggleFromMenu),
            keyEquivalent: ""
        )
        toggle.target = self
        toggleItem = toggle
        let autoFade = menu.addItem(
            withTitle: "Auto-Fade",
            action: #selector(toggleAutoFadeFromMenu),
            keyEquivalent: ""
        )
        autoFade.target = self
        autoFade.state = isAutoFadeEnabled ? .on : .off
        autoFadeItem = autoFade
        let clearItem = menu.addItem(withTitle: "Clear", action: #selector(clearFromMenu), keyEquivalent: "")
        clearItem.target = self
        let login = menu.addItem(
            withTitle: "Open at Login",
            action: #selector(toggleLoginItem),
            keyEquivalent: ""
        )
        login.target = self
        loginItem = login
        menu.delegate = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit", action: #selector(quitFromMenu), keyEquivalent: "q")
        quit.target = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        switch menuBarStatus {
        case .idle:
            if let image = NSImage(
                systemSymbolName: "pencil.tip",
                accessibilityDescription: "Screen Draw — Idle"
            ) {
                image.isTemplate = true
                image.size = NSSize(width: 18, height: 18)
                button.image = image
                button.title = ""
            } else {
                button.image = nil
                button.title = "Draw"
            }
            button.toolTip = "ScreenDraw — Idle (⌃⌥B to draw)"
        case .drawing:
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed]))
            if let base = NSImage(
                systemSymbolName: "pencil.circle.fill",
                accessibilityDescription: "Screen Draw — Drawing"
            ), let image = base.withSymbolConfiguration(config) {
                image.isTemplate = false
                button.image = image
                button.title = ""
            } else {
                button.image = nil
                button.title = "● Draw"
            }
            button.toolTip = "ScreenDraw — Drawing (⌃⌥B click-through, Esc clear)"
        case .inkVisible:
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.systemOrange]))
            if let base = NSImage(
                systemSymbolName: "pencil.circle",
                accessibilityDescription: "Screen Draw — Click-through with ink"
            ), let image = base.withSymbolConfiguration(config) {
                image.isTemplate = false
                button.image = image
                button.title = ""
            } else {
                button.image = nil
                button.title = "○ Draw"
            }
            button.toolTip = "ScreenDraw — Click-through (ink on screen; ⌃⌥B to resume)"
        }
    }

    @objc private func toggleFromMenu() {
        DispatchQueue.main.async { [weak self] in
            self?.toggle()
        }
    }

    @objc private func toggleAutoFadeFromMenu() {
        toggleAutoFade()
    }

    @objc private func clearFromMenu() {
        clear()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLoginItem()
        autoFadeItem?.state = isAutoFadeEnabled ? .on : .off
        toggleItem?.state = isDrawing ? .on : .off
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("%@", "ScreenDraw: Open at Login failed: \(error)" as NSString)
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func scheduleFadeTimerIfNeeded() {
        stopFadeTimer()
        guard let delay = board.nextFadeTickDelay(at: Date()) else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.fadeTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func stopFadeTimer() {
        fadeTimer?.invalidate()
        fadeTimer = nil
    }

    private func fadeTick() {
        fadeTimer = nil
        let now = Date()
        var dirtyByDisplay = board.fadingDirtyRects(at: now)
        let removedByDisplay = board.pruneExpired(at: now)
        for (display, removedMarks) in removedByDisplay {
            let rects = removedMarks.map(\.boundingRect)
            dirtyByDisplay[display, default: []].append(contentsOf: rects)
        }
        for (display, rects) in dirtyByDisplay {
            invalidateRects(rects, on: display)
        }
        if !removedByDisplay.isEmpty {
            updateStatusIcon()
        }
        scheduleFadeTimerIfNeeded()
    }

    private func rebuildPanels() {
        guard !rebuilding else { return }
        rebuilding = true
        defer { rebuilding = false }
        let drawing = isDrawing
        for panel in panels {
            (panel.contentView as? OverlayCanvas)?.commitOpenText()
        }
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        for screen in NSScreen.screens {
            let canvas = OverlayCanvas(displayID: screenDisplayID(screen), session: self)
            let panel = OverlayPanel(screen: screen, canvas: canvas)
            panel.ignoresMouseEvents = !drawing
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        if drawing, let panel = panelUnderMouse() {
            takeKeys(for: panel)
        }
    }

    private func panelUnderMouse() -> OverlayPanel? {
        let mouse = NSEvent.mouseLocation
        return panels.first { $0.frame.contains(mouse) } ?? panels.first
    }

    private func takeKeys(for panel: OverlayPanel) {
        // .nonactivatingPanel can become key while the other app stays active.
        focus(panel)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.isDrawing else { return }
            self.focus(panel)
        }
    }

    private func focus(_ panel: OverlayPanel) {
        panel.orderFrontRegardless()
        panel.makeKey()
        guard let canvas = panel.contentView as? OverlayCanvas else { return }
        if canvas.isEditingText { return }
        panel.makeFirstResponder(canvas)
    }

    private func returnKeys() {
        // resignKey() only notifies. orderOut is what makes WindowServer drop key,
        // including when no other app can be activated. Every panel goes out before
        // any comes back, so key cannot hop onto another one. The pair is one update,
        // and orderFrontRegardless does not make the panel key, so the ink stays put.
        for panel in panels {
            panel.orderOut(nil)
        }
        for panel in panels {
            panel.orderFrontRegardless()
            (panel.contentView as? OverlayCanvas)?.needsDisplay = true
        }
    }

    private func cancelDrafts() {
        for panel in panels {
            (panel.contentView as? OverlayCanvas)?.cancelDraft()
        }
    }

    private func redraw(_ display: CGDirectDisplayID?) {
        for panel in panels {
            guard let canvas = panel.contentView as? OverlayCanvas else { continue }
            if display == nil || canvas.displayID == display {
                canvas.needsDisplay = true
            }
        }
    }

    private func invalidateRects(_ rects: [CGRect], on display: CGDirectDisplayID) {
        guard !rects.isEmpty else { return }
        for panel in panels {
            guard let canvas = panel.contentView as? OverlayCanvas, canvas.displayID == display else {
                continue
            }
            for rect in rects {
                let clipped = rect.intersection(canvas.bounds)
                if !clipped.isNull, !clipped.isEmpty {
                    canvas.setNeedsDisplay(clipped)
                }
            }
        }
    }

    private func startIPCServer() {
        let envSocket = ProcessInfo.processInfo.environment["SCREENDRAW_SOCKET"]
        let socketPath = (envSocket?.isEmpty == false) ? envSocket! : InkSocketPaths.defaultSocketPath
        let server = InkSocketServer(socketPath: socketPath) { [weak self] request in
            if Thread.isMainThread {
                return self?.handleIPCRequest(request)
                    ?? InkIPCResponse(ok: false, error: "ScreenDraw is shutting down")
            }
            return DispatchQueue.main.sync {
                self?.handleIPCRequest(request)
                    ?? InkIPCResponse(ok: false, error: "ScreenDraw is shutting down")
            }
        }
        do {
            try server.start()
            ipcServer = server
        } catch {
            NSLog("%@", "ScreenDraw: IPC server failed to start at \(socketPath): \(error)" as NSString)
        }
    }

    private func handleIPCRequest(_ request: InkIPCRequest) -> InkIPCResponse {
        switch request {
        case .show(let payload):
            return applyIPCShow(payload)
        case .clear(let payload):
            return applyIPCClear(payload)
        }
    }

    private func applyIPCShow(_ payload: InkShowPayload) -> InkIPCResponse {
        do {
            for spec in payload.marks {
                try spec.validate()
            }
            if let duration = payload.duration, (!duration.isFinite || duration <= 0) {
                return InkIPCResponse(ok: false, error: "--duration must be a positive number of seconds")
            }

            let screens = NSScreen.screens
            let mainID = CGMainDisplayID()
            let descriptors = screens.map { screen in
                let id = screenDisplayID(screen)
                return DisplayDescriptor(
                    id: id,
                    frame: screen.frame,
                    backingScaleFactor: screen.backingScaleFactor,
                    isMain: id == mainID
                )
            }
            let activeID = activeDisplayID(from: screens)
            let targetDisplay = try InkCoordinates.resolveDisplay(
                selector: payload.display,
                displays: descriptors,
                activeDisplayID: activeID
            )

            var dirtyDisplays = Set<CGDirectDisplayID>([targetDisplay.id])
            if payload.replace {
                if let group = payload.group {
                    let removed = board.removeGroup(group)
                    dirtyDisplays.formUnion(removed.keys)
                } else {
                    board.removeAll()
                    dirtyDisplays.formUnion(descriptors.map(\.id))
                }
            }

            let expiresAt: Date?
            let fadeDuration: TimeInterval
            if let duration = payload.duration {
                expiresAt = Date().addingTimeInterval(duration)
                fadeDuration = duration > InkFade.fadeDuration
                    ? InkFade.fadeDuration
                    : min(0.2, duration * 0.3)
            } else {
                expiresAt = nil
                fadeDuration = InkFade.fadeDuration
            }

            for spec in payload.marks {
                let mark = try spec.toInkMark(
                    display: targetDisplay,
                    units: payload.units,
                    group: payload.group,
                    expiresAt: expiresAt,
                    fadeDuration: fadeDuration,
                    nextBadgeNumber: { self.board.nextBadgeNumber() }
                )
                board.add(mark, on: targetDisplay.id)
            }

            for panel in panels {
                panel.orderFrontRegardless()
            }
            for displayID in dirtyDisplays {
                redraw(displayID)
            }
            updateStatusIcon()
            scheduleFadeTimerIfNeeded()
            return InkIPCResponse(ok: true, count: payload.marks.count)
        } catch {
            return InkIPCResponse(ok: false, error: error.localizedDescription)
        }
    }

    private func applyIPCClear(_ payload: InkClearPayload) -> InkIPCResponse {
        if let group = payload.group {
            let removed = board.removeGroup(group)
            let count = removed.values.reduce(0) { $0 + $1.count }
            for displayID in removed.keys {
                redraw(displayID)
            }
            updateStatusIcon()
            scheduleFadeTimerIfNeeded()
            return InkIPCResponse(ok: true, count: count)
        }
        clear()
        return InkIPCResponse(ok: true)
    }

    private func activeDisplayID(from screens: [NSScreen]) -> CGDirectDisplayID? {
        let mouse = NSEvent.mouseLocation
        if let underMouse = screens.first(where: { $0.frame.contains(mouse) }) {
            return screenDisplayID(underMouse)
        }
        if let main = NSScreen.main {
            return screenDisplayID(main)
        }
        return screens.first.map(screenDisplayID)
    }
}

private func screenDisplayID(_ screen: NSScreen) -> CGDirectDisplayID {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber else { return 0 }
    return number.uint32Value
}
