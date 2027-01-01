import AppKit
import Carbon.HIToolbox

/// Observed on the main run loop alongside shortcut input.
final class SystemEventMonitor: NSObject {
    private static let lock = Notification.Name("com.apple.screenIsLocked")
    private static let unlock = Notification.Name("com.apple.screenIsUnlocked")
    private var locked = false
    private var inactive = false
    private var asleep = false
    private var screenOff = false

    private let center: NotificationCenter
    var interrupted: () -> Void = {}

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
        super.init()
        for name in [Self.lock, Self.unlock] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)),
                                                                 name: name, object: nil)
        }
        for name in [NSWorkspace.willPowerOffNotification, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(receive(_:)), name: name, object: nil)
        }
    }

    // A workspace notification can originate off main. Deliver just its name
    // synchronously, so a pending key release cannot overtake an interruption.
    @objc private func receive(_ notification: Notification) {
        performSelector(onMainThread: #selector(handle(_:)), with: notification.name as NSString, waitUntilDone: true)
    }

    @MainActor @objc
    private func handle(_ name: Notification.Name) {
        switch name {
        case Self.lock: locked = true
        case Self.unlock: locked = false
        case NSWorkspace.willSleepNotification: asleep = true
        case NSWorkspace.didWakeNotification: asleep = false
        case NSWorkspace.screensDidSleepNotification: screenOff = true
        case NSWorkspace.screensDidWakeNotification: screenOff = false
        case NSWorkspace.sessionDidResignActiveNotification: inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
        default: break
        }
        interrupted()
    }

    public var sessionIssue: String? {
        if self.locked || inactive || asleep || screenOff { return "Session inactive or display asleep" }
        if IsSecureEventInputEnabled() { return "Secure Input is active. Leave the password field and retry." }
        // An explicit lock need not put the display to sleep. Also check for
        // loginwindow UI using only public on-screen metadata, never pixels.
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else {
            return "Cannot confirm an unlocked session"
        }
        let locked = windows.contains { window in
            guard window[kCGWindowOwnerName as String] as? String == "loginwindow",
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return rect.width > 200 && rect.height > 150
        }
        return locked ? "Screen lock detected" : nil
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        center.removeObserver(self)
    }
}
