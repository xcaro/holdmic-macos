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
        read(objects: { try $0.objectIDs() }, word: { try $0.word() }, string: { try $0.string() })
    }

    static func read(objects: (Property) throws -> [AudioObjectID], word: (Property) throws -> UInt32,
                     string: (Property) throws -> String) -> Self {
        var usage = Self()
        let list = Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        guard let processes = try? objects(list) else {
            usage.incomplete = true
            return usage
        }
        for process in processes {
            // DeviceIsRunningSomewhere can also be true during playback on a duplex device.
            guard let running = try? word(Property(process, kAudioProcessPropertyIsRunningInput)) else {
                usage.incomplete = true
                continue
            }
            guard running != 0 else { continue }
            let devices = Property(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)
            let inputs = Set((try? objects(devices)) ?? []).subtracting([kAudioObjectUnknown])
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
