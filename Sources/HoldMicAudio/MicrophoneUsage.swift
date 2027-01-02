import CoreAudio
import Foundation

/// A read-only snapshot of input clients. A muted or unselected device can still have clients.
package struct MicrophoneUsage: Equatable, Sendable {
    package struct Client: Equatable, Sendable {
        package let object: AudioObjectID
        package let pid: pid_t?
        package let bundleID: String?
        package let inputs: Set<AudioObjectID>
    }

    package private(set) var clients = [Client]()
    package private(set) var names = [AudioObjectID: String]()
    package private(set) var incomplete = false

    package static func current() -> Self {
        read(objects: { try $0.objectIDs() }, word: { try $0.word() }, string: { try $0.string() },
             channels: { try $0.buffer(Hardware.channels) })
    }

    static func read(objects: (Property) throws -> [AudioObjectID], word: (Property) throws -> UInt32,
                     string: (Property) throws -> String, channels: (Property) throws -> UInt32) -> Self {
        var usage = Self()
        let list = Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        guard let processes = try? objects(list) else {
            usage.incomplete = true
            return usage
        }
        var hasInput = [AudioObjectID: Bool]()
        for process in processes {
            // DeviceIsRunningSomewhere can also be true during playback on a duplex device.
            guard let running = try? word(Property(process, kAudioProcessPropertyIsRunningInput)) else {
                usage.incomplete = true
                continue
            }
            guard running != 0 else { continue }
            let devices = Property(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)
            // HAL can include playback-only devices even in the input-scoped list.
            // Check the same channel configuration as the microphone picker, once per scan.
            let inputs = Set((try? objects(devices)) ?? []).filter { id in
                guard id != kAudioObjectUnknown else { return false }
                if let known = hasInput[id] { return known }
                let config = Property(id, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
                let count = try? channels(config)
                if count == nil { usage.incomplete = true }
                let valid = (count ?? 0) > 0
                hasInput[id] = valid
                return valid
            }
            if inputs.isEmpty { usage.incomplete = true }
            let pid = (try? word(Property(process, kAudioProcessPropertyPID))).map(pid_t.init(bitPattern:))
            let bundleID = try? string(Property(process, kAudioProcessPropertyBundleID))
            usage.clients.append(Client(object: process, pid: pid.flatMap { $0 > 0 ? $0 : nil },
                                        bundleID: bundleID?.isEmpty == false ? bundleID : nil, inputs: inputs))
            for input in inputs where usage.names[input] == nil {
                let name = try? string(Property(input, kAudioObjectPropertyName))
                usage.names[input] = name?.isEmpty == false ? name : "Input #\(input)"
            }
        }
        return usage
    }
}
