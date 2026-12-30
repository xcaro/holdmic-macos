import HoldMicCore
import CoreAudio

extension Hardware: ControlIO {
    private func property(_ control: Control, _ device: InputDevice) -> Property {
        let selector = control.kind == .mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar
        return Property(device.object, selector, kAudioObjectPropertyScopeInput, control.channel)
    }

    public func read(_ control: Control, on device: InputDevice) throws -> Float? {
        let p = property(control, device)
        guard p.present else { return nil }
        let bits = try p.word()
        return control.kind == .mute ? Float(bits) : Float(bitPattern: bits)
    }

    public func writable(_ control: Control, on device: InputDevice) -> Bool {
        property(control, device).writable
    }

    public func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        try verifyIdentity(device)
        let p = property(control, device)
        guard p.writable else { throw HardwareError("Read-only \(control.kind)") }
        try p.write(control.kind == .mute ? UInt32(value) : value.bitPattern)
    }
}
