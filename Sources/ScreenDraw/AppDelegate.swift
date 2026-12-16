import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = DrawSession()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        session.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.stop()
    }
}
