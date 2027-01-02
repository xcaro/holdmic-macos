import CoreAudio
import Foundation
import HoldMicCore

struct HardwareError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct Property: Hashable {
    let object: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope
    let element: AudioObjectPropertyElement

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) {
        self.object = object
        self.selector = selector
        self.scope = scope
        self.element = element
    }

    var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    func check(_ status: OSStatus) throws {
        if status != noErr {
            throw HardwareError("HAL #\(object) [\(String(selector, radix: 16)), \(element)] OSStatus \(status)")
        }
    }

    var present: Bool {
        var a = address
        return AudioObjectHasProperty(object, &a)
    }

    var writable: Bool {
        var a = address
        var settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(object, &a, &settable) == noErr && settable.boolValue
    }

    func read(_ pointer: UnsafeMutableRawPointer, capacity: UInt32) throws -> UInt32 {
        var a = address
        var size = capacity
        try check(AudioObjectGetPropertyData(object, &a, 0, nil, &size, pointer))
        guard size <= capacity else { throw HardwareError("Invalid HAL response size") }
        return size
    }

    // Integer properties and Float32 bit patterns are both four bytes.
    func word() throws -> UInt32 {
        var bits: UInt32 = 0
        guard try read(&bits, capacity: 4) == 4 else { throw HardwareError("Short HAL value") }
        return bits
    }

    func string() throws -> String {
        var value: Unmanaged<CFString>?
        let size = UInt32(MemoryLayout.size(ofValue: value))
        guard try read(&value, capacity: size) == size, let value else {
            throw HardwareError("Missing device string #\(object)")
        }
        return value.takeRetainedValue() as String
    }

    func objectIDs() throws -> [AudioObjectID] {
        try buffer { data, bytes in
            let stride = MemoryLayout<AudioObjectID>.stride
            guard bytes % stride == 0 else { throw HardwareError("Incomplete device list") }
            return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: AudioObjectID.self), count: bytes / stride))
        }
    }

    func buffer<T>(_ body: (UnsafeMutableRawPointer, Int) throws -> T) throws -> T {
        var a = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size))
        let memory = UnsafeMutableRawPointer.allocate(byteCount: max(1, Int(size)), alignment: 16)
        defer { memory.deallocate() }
        let count = try read(memory, capacity: size)
        return try body(memory, Int(count))
    }
}

public final class Hardware {
    static let devices = Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
    static let defaultInput = Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)

    public var defaultInputObject: AudioObjectID? {
        try? Self.defaultInput.word()
    }

    public init() {}

    static func channels(_ pointer: UnsafeMutableRawPointer, bytes: Int) throws -> UInt32 {
        let header = MemoryLayout<AudioBufferList>.offset(of: \.mBuffers)!
        guard bytes >= header else { throw HardwareError("Missing input configuration") }
        let count = Int(pointer.load(as: UInt32.self))
        guard count <= (bytes - header) / MemoryLayout<AudioBuffer>.stride else {
            throw HardwareError("Incomplete input configuration")
        }
        let buffers = UnsafeMutableAudioBufferListPointer(pointer.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + $1.mNumberChannels }
    }

    // This only gates the picker. The silencer still verifies actual readback.
    static func supportsControl(channels: UInt32, writable: (UInt32) -> Bool) -> Bool {
        channels > 0 && (writable(0) || (1...channels).allSatisfy(writable))
    }

    public func inventory() -> Inventory {
        var inputs = [InputDevice]()
        var issues = [String]()
        let defaultID = defaultInputObject
        do {
            for id in try Self.devices.objectIDs() {
                do {
                    let config = Property(id, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
                    guard config.present else { continue }
                    let count = try config.buffer(Self.channels)
                    guard count > 0, try Property(id, kAudioDevicePropertyDeviceIsAlive).word() == 1 else { continue }
                    let uid = try Property(id, kAudioDevicePropertyDeviceUID).string()
                    guard !uid.isEmpty, !inputs.contains(where: { $0.uid == uid }) else {
                        throw HardwareError("Missing or duplicate device UID #\(id)")
                    }
                    let name = (try? Property(id, kAudioObjectPropertyName).string()) ?? "Input #\(id)"
                    let supported = Self.supportsControl(channels: count) { channel in
                        Property(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, channel).writable ||
                        Property(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, channel).writable
                    }
                    // Optional display metadata must never exclude an otherwise usable input.
                    let transport = try? Property(id, kAudioDevicePropertyTransportType).word()
                    inputs.append(InputDevice(object: id, uid: uid, name: name, channels: count,
                                              supportsControl: supported, isDefault: id == defaultID,
                                              isVirtual: transport == kAudioDeviceTransportTypeVirtual))
                } catch { issues.append(error.localizedDescription) }
            }
        } catch { issues.append(error.localizedDescription) }
        return Inventory(devices: inputs, issues: issues)
    }

    public func diagnostics(_ device: InputDevice) -> [String] {
        (0...device.channels).map { channel in
            let label = channel == 0 ? "main" : "ch\(channel)"
            func describe(_ selector: AudioObjectPropertySelector) -> String {
                let p = Property(device.object, selector, kAudioObjectPropertyScopeInput, channel)
                guard p.present else { return "—" }
                guard let value = try? p.word() else { return "?" }
                let string = selector == kAudioDevicePropertyMute ? String(value) : String(Float(bitPattern: value))
                return string + (p.writable ? " (rw)" : " (ro)")
            }
            return "  \(label): mute=\(describe(kAudioDevicePropertyMute)) volume=\(describe(kAudioDevicePropertyVolumeScalar))"
        }
    }
}
