import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem
import HoldMicCore

// Main run loop, common modes (including while NSMenu is tracking).
public final class GlobalKeys {
    public var shortcut: Shortcut = .rightOption {
        didSet {
            resetHold()
            hotKey = nil
            updateHotKey()
        }
    }
    public var held = false {
        didSet { if oldValue && !held { resetHold() } }
    }
    public var paused = false {
        didSet {
            resetHold()
            updateHotKey()
        }
    }
    public var send: (TalkMachine.Event) -> Void = { _ in }
    public var listening: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    public var registered: Bool { hotKey != nil }
    public var onlyWhenAlone = false {
        didSet { resetHold() }
    }

    private var active = false
    private var hotKey: FunctionHotKey?
    private var confirmedKeyDown = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var missedChecks = 0
    private var optionHold = OptionHold()
    var readOption = Shortcut.OptionState.current
    private var cancelledOption = false
    private var lastOptionAudit: TimeInterval?
    var pollConflict: (TimeInterval) -> Bool = { interval in
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return GlobalKeys.hasOtherModifier(flags) ||
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < interval
    }

    private static func hasOtherModifier(_ flags: CGEventFlags) -> Bool {
        !flags.intersection([.maskControl, .maskCommand, .maskShift, .maskSecondaryFn]).isEmpty ||
            flags.rawValue & UInt64(NX_DEVICELALTKEYMASK) != 0
    }

    private func cancelOption() {
        cancelledOption = true
        interrupt()
    }
    private var observers: [NSObjectProtocol] = []
    private var inactive = false
    private var asleep = false
    private var screenOff = false

    public init() {
        let center = NSWorkspace.shared.notificationCenter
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
                interrupt()
            })
        }
    }

    public func start(request: Bool = false) {
        if listening { return }
        if tap != nil { stop() }
        active = true
        defer { updateHotKey() }
        guard CGPreflightListenEventAccess() || (request && CGRequestListenEventAccess()) else { return }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                           options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, context in
            if let context {
                Unmanaged<GlobalKeys>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
        let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        self.source = source
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    public func stop() {
        active = false
        hotKey = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        resetHold()
    }

    private func updateHotKey() {
        guard active, !paused, tap == nil, shortcut.isFunctionKey else {
            if registered && held { interrupt() }
            hotKey = nil
            return
        }
        if hotKey == nil {
            hotKey = FunctionHotKey(shortcut) { [weak self] edge in
                self?.receive(edge)
            }
        }
    }

    func receive(_ edge: Shortcut.Edge) {
        guard !paused, edge == (held ? .up : .down) else { return }
        resetHold()
        if edge == .down && shortcut.canPoll && onlyWhenAlone { send(.soloDown) }
        else { send(edge == .down ? .down : .up) }
    }

    public func resetHold() {
        optionHold = OptionHold()
        missedChecks = 0
        confirmedKeyDown = false
    }

    private func interrupt() {
        resetHold()
        send(.interrupted)
    }

    func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interrupt()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let key = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown && key == kVK_ANSI_Q && event.flags.contains([.maskControl, .maskCommand]) {
            interrupt()
            return
        }
        if onlyWhenAlone && shortcut.canPoll && !paused {
            if cancelledOption {
                if key == shortcut.code && (type == .keyUp ||
                    (type == .flagsChanged && Shortcut.OptionState(flags: event.flags) == .other)) {
                    cancelledOption = false
                }
                return
            }
            if held && key != shortcut.code && (type == .keyDown || type == .flagsChanged) {
                cancelOption()
                return
            }
            if key == shortcut.code && Self.hasOtherModifier(event.flags) {
                cancelOption()
                return
            }
        }
        guard let edge = shortcut.edge(type: type, key: key, flags: event.flags,
                         repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, held: held) else { return }
        receive(edge)
    }

    // A lost up must never behave like the release of Push to Mute.
    public func auditHeldKey() {
        guard !paused else { return }
        if shortcut.canPoll {
            let state = readOption()
            if onlyWhenAlone {
                let now = ProcessInfo.processInfo.systemUptime
                let interval = now - (lastOptionAudit ?? now)
                lastOptionAudit = now
                if state == .other { cancelledOption = false }
                if cancelledOption { return }
                // With limited access we only get the age of the last keystroke.
                // Include the release sample so a short chord cannot open the mic.
                if !listening && (held || state == .right) && pollConflict(interval) {
                    cancelOption()
                    return
                }
            }
            if let event = optionHold.update(state, held: held) {
                if case .down = event, onlyWhenAlone { send(.soloDown) }
                else { send(event) }
            }
            return
        }
        guard held else { return }
        guard listening || registered else { interrupt(); return }
        let down = shortcut.physicallyHeld
        // Without Input Monitoring, Quartz may never expose this key's
        // state. In that case rely on the registered release and timeout.
        if down { confirmedKeyDown = true }
        if registered && !confirmedKeyDown { return }
        missedChecks = down ? 0 : missedChecks + 1
        if missedChecks >= 2 { interrupt() }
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
        stop()
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }
}
