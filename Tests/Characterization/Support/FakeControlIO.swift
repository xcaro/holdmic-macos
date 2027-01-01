import HoldMicCore

let mute = Control(.mute)
let gain = Control(.volume)

final class FakeControlIO: ControlIO {
    struct Write: Equatable {
        let uid: String
        let control: Control
        let value: Float
        init(_ uid: String, _ control: Control, _ value: Float) {
            self.uid = uid
            self.control = control
            self.value = value
        }
    }
    var levels: [String: [Control: Float]] = ["a": [mute: 0, gain: 0.75], "b": [mute: 0, gain: 0.5]]
    var inputs = one
    var ignored: Set<Control> = []
    var rejected: Set<Control> = []
    var rejectedByUID: [String: Set<Control>] = [:]
    var unreadable: Set<Control> = []
    var writes: [Write] = []
    var beforeRead: ((String, Control) -> Void)?
    var beforeWrite: (() throws -> Void)?
    func read(_ control: Control, on device: InputDevice) throws -> Float? {
        beforeRead?(device.uid, control)
        if unreadable.contains(control) { throw Failure("read") }
        return levels[device.uid]?[control]
    }
    func writable(_ control: Control, on device: InputDevice) -> Bool { levels[device.uid]?[control] != nil }
    func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        try beforeWrite?()
        writes.append(Write(device.uid, control, value))
        if rejected.contains(control) || rejectedByUID[device.uid]?.contains(control) == true {
            throw Failure("rejected")
        }
        if !ignored.contains(control) { levels[device.uid]?[control] = value }
    }
}
