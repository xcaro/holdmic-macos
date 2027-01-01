import AppKit
import HoldMicCore
import HoldMicMac

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: Model?
    private var menu: StatusMenu?
    private var lock: SessionLock?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            let folder = support.appendingPathComponent("HoldMic", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            lock = SessionLock(folder: folder)
            guard lock != nil else {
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.terminationReason != .userQuit && model.terminationReason != .updating else {
            return .terminateNow
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = event?.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        switch reason {
        case OSType(kAEShutDown): model.terminationReason = .shutdown
        case OSType(kAERestart): model.terminationReason = .restart
        case OSType(kAEReallyLogOut): model.terminationReason = .logout
        default: model.terminationReason = .unexpected
        }
        return .terminateNow
    }

    // Called only for a handoff initiated by an updater.
    func prepareForUpdate() {
        model?.send(.interrupted)
        model?.terminationReason = .updating
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
        menu?.stopMotion()
        lock = nil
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
