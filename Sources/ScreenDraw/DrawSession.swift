import AppKit
import ServiceManagement

final class DrawSession: NSObject, NSMenuDelegate {
    private let board = InkBoard()
    private let hotkey = GlobalHotKey()
    private var panels: [OverlayPanel] = []
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var loginItem: NSMenuItem?
    private var screenObserver: NSObjectProtocol?
    private var started = false
    private var rebuilding = false

    private(set) var isDrawing = false
    var tool: DrawTool = .freehand
    private(set) var colorIndex = 0

    var color: NSColor {
        InkPalette.colors[colorIndex]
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
    }

    func stop() {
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

    func selectColor(_ index: Int) {
        guard InkPalette.colors.indices.contains(index) else { return }
        colorIndex = index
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
        board.add(mark, on: display)
        redraw(display)
    }

    func undo() {
        guard let display = board.undo() else { return }
        redraw(display)
    }

    func clear() {
        cancelDrafts()
        board.removeAll()
        redraw(nil)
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
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Screen Draw") {
            image.isTemplate = true
            image.size = NSSize(width: 18, height: 18)
            item.button?.image = image
        } else {
            item.button?.title = "Draw"
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let toggle = menu.addItem(
            withTitle: "Toggle Draw",
            action: #selector(toggleFromMenu),
            keyEquivalent: ""
        )
        toggle.target = self
        toggleItem = toggle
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
    }

    @objc private func toggleFromMenu() {
        DispatchQueue.main.async { [weak self] in
            self?.toggle()
        }
    }

    @objc private func clearFromMenu() {
        clear()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLoginItem()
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
}

private func screenDisplayID(_ screen: NSScreen) -> CGDirectDisplayID {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber else { return 0 }
    return number.uint32Value
}
