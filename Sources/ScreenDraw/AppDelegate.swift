import AppKit
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = DrawSession()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installSignalHandlers()
        session.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
        session.stop()
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
