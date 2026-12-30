import AppKit
import HoldMicMac

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: Model?
    private var menu: StatusMenu?
    private var lock: Int32 = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            let folder = support.appendingPathComponent("HoldMic", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            lock = open(folder.appendingPathComponent("session.lock").path, O_CREAT | O_RDWR, 0o600)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
                throw NSError(domain: "HoldMic", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "HoldMic is already running or cannot lock its recovery file."
                ])
            }
            let model = try Model(folder: folder)
            self.model = model
            menu = StatusMenu(model: model)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "HoldMic could not start safely"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
        if lock >= 0 { close(lock) }
    }

    static func main() {
        let app = NSApplication.shared
        // Run through Launch Services to check the signed bundle's own access.
        // No audio session, permission prompt or keyboard event loop.
        if CommandLine.arguments.contains("--check-shortcut") {
            let keys = GlobalKeys()
            print("Input Monitoring granted:", CGPreflightListenEventAccess())
            keys.start()
            print("Keyboard event tap enabled:", keys.listening)
            keys.stop()
            print("Session:", keys.sessionIssue ?? "ready")
            return
        }
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
