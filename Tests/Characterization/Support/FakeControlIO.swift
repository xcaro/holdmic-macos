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
    var beforeInventory: (() -> Void)?
    var ignored: Set<Control> = []
    var rejected: Set<Control> = []
    var rejectedByUID: [String: Set<Control>] = [:]
    var unreadable: Set<Control> = []
    var readOnly: Set<Control> = []
    var writes: [Write] = []
    var beforeRead: ((String, Control) -> Void)?
    private var didRead: ((String, Control, Float) -> Void)?
    var beforeWrite: (() throws -> Void)?
    func read(_ control: Control, on device: InputDevice) throws -> Float? {
        beforeRead?(device.uid, control)
        if unreadable.contains(control) { throw Failure("read") }
        let value = levels[device.uid]?[control]
        if let value { didRead?(device.uid, control, value) }
        return value
    }
    func writable(_ control: Control, on device: InputDevice) -> Bool {
        levels[device.uid]?[control] != nil && !readOnly.contains(control)
    }
    func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        try beforeWrite?()
        writes.append(Write(device.uid, control, value))
        if readOnly.contains(control) || rejected.contains(control) || rejectedByUID[device.uid]?.contains(control) == true {
            throw Failure("rejected")
        }
        if !ignored.contains(control) { levels[device.uid]?[control] = value }
    }

    // Record the write count at successful readback, including both layers
    // before the first gain increase or native unmute on a dual-mute input.
    func checkVerifiedJoin(_ uid: String, dual: Bool, during action: () -> Void) throws {
        let start = writes.count
        var confirmed = [Control: Int]()
        didRead = { [unowned self] input, key, value in
            guard input == uid, confirmed[key] == nil, writes[start...].contains(Write(uid, key, value)),
                  (key == mute && value == 1) || (key == gain && value == 0) else { return }
            confirmed[key] = writes.count
        }
        action()
        didRead = nil
        guard let opening = writes[start...].firstIndex(where: {
            $0.uid == uid && (($0.control == mute && $0.value == 0) || ($0.control == gain && $0.value > 0))
        }) else { throw Failure("No opening write for \(uid)") }
        for key in dual ? [mute, gain] : [mute] {
            guard let read = confirmed[key], read <= opening else { throw Failure("Unverified \(key) on \(uid)") }
        }
    }
}
