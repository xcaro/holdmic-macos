import Carbon.HIToolbox
import CoreGraphics
import os

extension Shortcut {
    var carbonModifiers: UInt32 {
        let flags = CGEventFlags(rawValue: modifiers)
        var result: UInt32 = 0
        if flags.contains(.maskShift) { result |= UInt32(shiftKey) }
        if flags.contains(.maskControl) { result |= UInt32(controlKey) }
        if flags.contains(.maskAlternate) { result |= UInt32(optionKey) }
        if flags.contains(.maskCommand) { result |= UInt32(cmdKey) }
        return result
    }
}

// Without a listen-only tap, ask macOS for just the selected F key.
// Keep this registration non-exclusive and remove it while recording.
final class FunctionHotKey {
    private static let nextID = OSAllocatedUnfairLock(initialState: UInt32(0))
    private let id: EventHotKeyID
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private let send: (Shortcut.Edge) -> Void
    private var pressed = false

    init?(_ shortcut: Shortcut, send: @escaping (Shortcut.Edge) -> Void) {
        guard shortcut.isFunctionKey else { return nil }
        let identifier = Self.nextID.withLock { counter in
            counter &+= 1
            return counter
        }
        id = EventHotKeyID(signature: 0x484D6963, id: identifier) // HMic
        self.send = send
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        guard InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<FunctionHotKey>.fromOpaque(context).takeUnretainedValue().receive(event)
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr,
        RegisterEventHotKey(UInt32(shortcut.code), shortcut.carbonModifiers, id, target, 0, &registration) == noErr
        else { return nil }
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var key = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
              key.signature == id.signature, key.id == id.id else { return OSStatus(eventNotHandledErr) }
        // A timeout or a manual mute can end the logical hold before key-up.
        // Require an actual release before accepting any further presses.
        let down = GetEventKind(event) == kEventHotKeyPressed
        if pressed != down {
            pressed = down
            send(down ? .down : .up)
        }
        return noErr
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }
}
