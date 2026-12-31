import AppKit
import Carbon.HIToolbox

/// Observed on the main run loop alongside shortcut input.
final class SystemEventMonitor {
    private var observers: [NSObjectProtocol] = []
    private var inactive = false
    private var asleep = false
    private var screenOff = false

    private let center: NotificationCenter
    var interrupted: () -> Void = {}

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                switch name {
                case NSWorkspace.willSleepNotification: asleep = true
                case NSWorkspace.didWakeNotification: asleep = false
                case NSWorkspace.screensDidSleepNotification: screenOff = true
                case NSWorkspace.screensDidWakeNotification: screenOff = false
                case NSWorkspace.sessionDidResignActiveNotification: inactive = true
                default: inactive = false
                }
                interrupted()
            })
        }
    }

    public var sessionIssue: String? {
        if inactive || asleep || screenOff { return "Session inactive or display asleep" }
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
        for token in observers { center.removeObserver(token) }
    }
}
