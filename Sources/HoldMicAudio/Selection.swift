import CoreAudio
import Foundation
import HoldMicCore

extension Property {
    func write(_ value: UInt32) throws {
        var a = address
        var bits = value
        try check(AudioObjectSetPropertyData(object, &a, 0, nil, 4, &bits))
    }
}

extension Hardware {
    func verifyIdentity(_ input: InputDevice) throws {
        guard try Property(input.object, kAudioDevicePropertyDeviceUID).string() == input.uid else {
            throw HardwareError("\(input.name) disconnected")
        }
    }
}

// Keep the exact same block and queue for matching remove calls. Clients
// reconcile again periodically, including if registration failed during unplug.
public final class InputObserver {
    private var registrations: [Property: AudioObjectPropertyListenerBlock] = [:]
    private let queue: DispatchQueue
    private let onChange: () -> Void
    public var onRestart: (() -> Void)?

    public init(queue: DispatchQueue, onChange: @escaping () -> Void) {
        self.queue = queue
        self.onChange = onChange
    }

    public func watch(_ inventory: Inventory, selectedUIDs: Set<String>) {
        let restart = Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyServiceRestarted)
        var wanted: Set<Property> = [Hardware.devices, Hardware.defaultInput, restart]
        for device in inventory.devices {
            let id = device.object
            wanted.insert(Property(id, kAudioDevicePropertyDeviceIsAlive))
            wanted.insert(Property(id, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput))
            guard selectedUIDs.contains(device.uid) else { continue }
            for element in 0...device.channels {
                for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
                    let p = Property(id, selector, kAudioObjectPropertyScopeInput, element)
                    if p.present { wanted.insert(p) }
                }
            }
        }
        for p in Set(registrations.keys).subtracting(wanted) { remove(p) }
        for p in wanted where registrations[p] == nil {
            var a = p.address
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                // A HAL service restart invalidates previously added listeners.
                if p == restart {
                    self?.registrations.removeAll()
                    self?.onRestart?()
                }
                self?.onChange()
            }
            if AudioObjectAddPropertyListenerBlock(p.object, &a, queue, block) == noErr {
                registrations[p] = block
            }
        }
    }

    private func remove(_ p: Property) {
        guard let block = registrations.removeValue(forKey: p) else { return }
        var a = p.address
        AudioObjectRemovePropertyListenerBlock(p.object, &a, queue, block)
    }

    deinit { for p in Array(registrations.keys) { remove(p) } }
}
