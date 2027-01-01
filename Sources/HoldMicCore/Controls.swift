import Foundation

public struct Control: Codable, Hashable {
    public enum Kind: String, Codable { case mute, volume }
    public let kind: Kind
    public let channel: UInt32

    public init(_ kind: Kind, _ channel: UInt32 = 0) {
        self.kind = kind
        self.channel = channel
    }

    var silent: Float { kind == .mute ? 1 : 0 }
}

public protocol ControlIO {
    // nil means absent. A failed read is never interpreted as zero.
    func read(_ control: Control, on device: InputDevice) throws -> Float?
    func writable(_ control: Control, on device: InputDevice) -> Bool
    func write(_ value: Float, to control: Control, on device: InputDevice) throws
}

struct Reading {
    var values: [Control: Float] = [:]
    var writable: Set<Control> = []
    var failures: [(control: Control, reason: String)] = []

    init(_ device: InputDevice, io: ControlIO) {
        for channel in 0...device.channels {
            for kind in [Control.Kind.mute, .volume] {
                let key = Control(kind, channel)
                do {
                    guard let value = try io.read(key, on: device) else { continue }
                    guard (0...1).contains(value), kind == .volume || value == 0 || value == 1 else {
                        failures.append((key, "Invalid \(kind) value"))
                        continue
                    }
                    values[key] = value
                    if io.writable(key, on: device) { writable.insert(key) }
                } catch { failures.append((key, error.localizedDescription)) }
            }
        }
    }

    // Each plan must cover the entire device. Prefer native mute, including
    // per-channel mute when no main mute is present.
    func plans(channels: UInt32) -> [[Control]] {
        var result: [[Control]] = []
        func add(_ keys: [Control]) {
            if !keys.isEmpty && writable.isSuperset(of: keys) && !result.contains(keys) { result.append(keys) }
        }
        let individual = (1...channels).map { Control(.mute, $0) }
        add([Control(.mute)])
        add(individual)
        add([Control(.volume)])
        add(individual.map { writable.contains($0) ? $0 : Control(.volume, $0.channel) })
        add((1...channels).map { Control(.volume, $0) })
        return result
    }

    func isSilent(channels: UInt32) -> Bool {
        func quiet(_ channel: UInt32) -> Bool {
            values[Control(.mute, channel)] == 1 || values[Control(.volume, channel)] == 0
        }
        return quiet(0) || (1...channels).allSatisfy(quiet)
    }
}
