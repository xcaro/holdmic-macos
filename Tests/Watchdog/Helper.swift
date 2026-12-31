import Foundation
import HoldMicCore

private final class FakeAudio: ControlIO {
    let folder: URL
    var levels: [Control: Float] = [Control(.mute): 0, Control(.volume): 0.75]
    var writes = ""
    init(_ folder: URL) { self.folder = folder }
    func read(_ control: Control, on device: InputDevice) throws -> Float? { levels[control] }
    func writable(_ control: Control, on device: InputDevice) -> Bool { levels[control] != nil }
    func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        guard SessionLock(folder: folder) == nil else { exit(2) }
        guard value == (control.kind == .mute ? 1 : 0) else { exit(3) }
        levels[control] = value
        writes += "\(control.kind) \(device.uid)\n"
        try Data(writes.utf8).write(to: folder.appendingPathComponent("writes"))
    }
}

@main enum Helper {
    static func main() {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        defer { try? Data().write(to: folder.appendingPathComponent("exit")) }
        WatchdogService.run(folder: folder, io: FakeAudio(folder)) {
            Inventory(devices: [InputDevice(object: 1, uid: "a", name: "A", channels: 1, supportsControl: true),
                                InputDevice(object: 2, uid: "b", name: "B", channels: 1, supportsControl: true)])
        }
    }
}
