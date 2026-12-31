import Foundation

/// Ephemeral connection tokens prevent a queued open (including key-up)
/// from transferring to an input that has since disconnected.
public struct LiveAuthorization {
    private struct Window {
        let start: TimeInterval
        let token: UUID
    }

    private var devices: [String: InputDevice] = [:]
    private var windows: [String: Window] = [:]
    private var members: Set<String> = []
    public private(set) var connections: [String: UUID] = [:]
    public private(set) var live: Set<String> = []

    public init() {}

    public mutating func clear() {
        live.removeAll()
        members.removeAll()
        windows.removeAll()
    }

    public mutating func cancelReconnect() {
        windows.removeAll()
    }

    public mutating func revoke(_ uid: String) {
        live.remove(uid)
        members.remove(uid)
        windows[uid] = nil
        if live.isEmpty { clear() }
    }

    public mutating func observe(_ inventory: Inventory, eligible: Set<String>, now: TimeInterval) {
        let inputs = inventory.devices.filter { eligible.contains($0.uid) }
        let current = Dictionary(uniqueKeysWithValues: inputs.map { ($0.uid, $0) })
        for (uid, old) in devices {
            if old.object != current[uid]?.object || old.channels != current[uid]?.channels {
                connections[uid] = nil
                live.remove(uid)
                windows[uid] = nil
            }
        }
        if live.isEmpty { clear() }
        for device in inputs where connections[device.uid] == nil {
            let token = UUID()
            connections[device.uid] = token
            if members.contains(device.uid) {
                windows[device.uid] = Window(start: now, token: token)
            }
        }
        devices = current
        windows = windows.filter { now - $0.value.start < 3 }
    }

    public mutating func open(_ requested: [String: UUID], selected: Set<String>) {
        clear()
        live = Set(requested.compactMap { connections[$0.key] == $0.value ? $0.key : nil })
        if !live.isEmpty { members = selected }
    }

    public func eligibleDefault(in inventory: Inventory, states: [String: AudioState], now: TimeInterval) -> InputDevice? {
        guard inventory.issues.isEmpty, let input = inventory.devices.first(where: \.isDefault),
              let window = windows[input.uid], connections[input.uid] == window.token,
              devices[input.uid]?.object == input.object, devices[input.uid]?.channels == input.channels,
              now >= window.start, now - window.start < 3, states[input.uid] == .muted,
              inventory.devices.contains(where: {
                  live.contains($0.uid) && states[$0.uid] == .live && devices[$0.uid]?.object == $0.object &&
                      devices[$0.uid]?.channels == $0.channels
              }) else { return nil }
        return input
    }

    public mutating func admit(_ input: InputDevice) {
        live.insert(input.uid)
        windows[input.uid] = nil
    }
}
