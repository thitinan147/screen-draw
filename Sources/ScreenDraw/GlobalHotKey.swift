import Carbon.HIToolbox
import Foundation

/// One system-wide hotkey. Carbon delivers it without an Accessibility prompt.
final class GlobalHotKey {
    var onPress: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    deinit {
        stop()
    }

    func start() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { hotKey.onPress?() }
                return noErr
            },
            1,
            &spec,
            context,
            &handlerRef
        )
        guard installed == noErr else {
            NSLog("ScreenDraw: InstallEventHandler failed (\(installed))")
            return
        }
        let id = EventHotKeyID(signature: fourCharCode("sdrw"), id: 1)
        let registered = RegisterEventHotKey(
            UInt32(kVK_ANSI_B),
            UInt32(controlKey | optionKey),
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if registered != noErr {
            NSLog("ScreenDraw: RegisterEventHotKey failed (\(registered))")
            // A failed registration does not return a hot key to unregister.
            hotKeyRef = nil
            stop()
        }
    }

    func stop() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}

private func fourCharCode(_ text: String) -> OSType {
    text.utf8.prefix(4).reduce(OSType(0)) { value, byte in
        (value << 8) | OSType(byte)
    }
}
