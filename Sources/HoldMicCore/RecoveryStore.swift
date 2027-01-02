import Foundation

struct Original: Codable, Equatable {
    let control: Control
    let value: Float
    var used: Bool
}

typealias Originals = [String: [Original]]

public enum Lifecycle: String, Codable {
    case inactive, active, recovering, restoring, preservingMute, completed
}

public enum Disposition: String, Codable {
    case controlled, pendingRestore, awaitingUserRestore
}

public struct JournalDevice: Codable, Equatable {
    public var disposition: Disposition
    var originals: [Original]
    public fileprivate(set) var channels: UInt32?
    public var verifiedMuted: Bool?

    // Element zero controls the whole input. A numbered channel can change
    // meaning when the stream layout changes, even if its index still exists.
    fileprivate func matchesMainControls(_ reading: Reading) -> Bool {
        reading.failures.isEmpty && !originals.isEmpty && reading.writable.count == originals.count
            && originals.allSatisfy { $0.control.channel == 0 && reading.writable.contains($0.control) }
    }
}

public struct Journal: Codable, Equatable {
    public private(set) var version = 2
    public var sessionID = UUID()
    public fileprivate(set) var generation: UInt64 = 0
    public var lifecycle = Lifecycle.inactive
    public var terminationReason: TerminationReason?
    public var privacyEnabled = false
    public var enabled = false
    public var blocked = false
    public var selectedUIDs: Set<String> = []
    public var dualMuteUIDs: Set<String> = []
    public var devices: [String: JournalDevice] = [:]

    public init() {}

    public var waiting: Set<String> {
        Set(devices.compactMap { $0.value.disposition == .awaitingUserRestore ? $0.key : nil })
    }

    fileprivate func validate() throws {
        guard version == 2, generation < UInt64.max, !selectedUIDs.contains(""),
              dualMuteUIDs.isSubset(of: selectedUIDs) else { throw JournalError.load }
        for (uid, device) in devices {
            let records = device.originals
            guard !uid.isEmpty, !records.isEmpty, device.channels != 0,
                  Set(records.map(\.control)).count == records.count,
                  records.allSatisfy({ (0...1).contains($0.value) &&
                      $0.control.channel <= (device.channels ?? UInt32.max) &&
                      ($0.control.kind != .mute || $0.value == 0 || $0.value == 1) }) else {
                throw JournalError.load
            }
        }
    }
}

public enum JournalError: LocalizedError {
    case load, save, incompatible

    public var errorDescription: String? {
        switch self {
        case .load: return "HoldMic can’t verify microphone recovery data. Microphones may be open."
        case .save: return "HoldMic couldn’t save the original microphone settings."
        case .incompatible: return "Microphone channels or controls changed. Check the microphone’s mute status."
        }
    }
}

protocol RecoveryStore: AnyObject {
    var entries: Originals { get }
    func verifyFile() throws
    func validate(_ device: InputDevice) throws
    func requiresChannelChangeForMute(_ device: InputDevice, verifiedChannels: UInt32?) throws -> Bool
    func save(_ records: [Original]?, device: InputDevice) throws
    func prepareChannelChange(_ device: InputDevice, before: Reading, plan: [Control]) throws
    func confirmChannelChange(_ device: InputDevice, after: Reading) throws
}

/// One writer, under session.lock. Commit the next generation before publishing
/// it in memory. A failed write or flush leaves the previous file intact.
public final class RecoveryLog: RecoveryStore {
    private let url: URL
    private var committedData: Data?
    public private(set) var journal: Journal
    var entries: Originals { journal.devices.mapValues(\.originals) }
    var beforeRename: (() throws -> Void)?

    public init(url: URL, migration: Journal = Journal(), allowMigration: Bool = true) throws {
        self.url = url
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            journal = Journal()
            return
        } catch { throw JournalError.load }

        committedData = data
        let decoder = JSONDecoder()
        if let v2 = try? decoder.decode(Journal.self, from: data) {
            try v2.validate()
            journal = v2
        } else {
            guard allowMigration, let old = try? decoder.decode(Originals.self, from: data) else {
                throw JournalError.load
            }
            // v1 has no session evidence. Unselected and disabled UIDs must
            // wait for a fresh restore decision, including after reconnect.
            var next = migration
            for (uid, entries) in old {
                let owned = next.enabled && next.selectedUIDs.contains(uid)
                next.devices[uid] = JournalDevice(disposition: owned ? .controlled : .awaitingUserRestore,
                                                  originals: entries)
            }
            try next.validate()
            journal = Journal()
            try commit(next)
        }
    }

    // Under session.lock the bytes must remain exactly as loaded or committed.
    // A matching in-memory journal alone cannot authorize a device write.
    func verifyFile() throws {
        do {
            guard try Data(contentsOf: url) == committedData else { throw JournalError.load }
        } catch CocoaError.fileReadNoSuchFile where committedData == nil {
            return
        } catch { throw JournalError.load }
    }

    public func update(_ change: (inout Journal) -> Void) throws {
        var next = journal
        change(&next)
        if next == journal { try verifyFile() }
        else { try commit(next) }
    }

    private func commit(_ proposed: Journal) throws {
        var next = proposed
        next.generation = journal.generation + 1
        try next.validate()
        do {
            let data = try JSONEncoder().encode(next)
            try AtomicFile.replace(url, with: data) { [self] in
                try beforeRename?()
                try verifyFile()
            }
            committedData = data
        } catch JournalError.load { throw JournalError.load }
        catch { throw JournalError.save }
        journal = next
    }

    func validate(_ device: InputDevice) throws {
        guard device.channels > 0 else { throw JournalError.incompatible }
        guard let saved = journal.devices[device.uid] else { return }
        guard saved.channels == nil || saved.channels == device.channels,
              saved.originals.allSatisfy({ $0.control.channel <= device.channels }) else {
            throw JournalError.incompatible
        }
    }

    // A previous successful mute on this connection can authorize a new
    // mute only. Opening and restoring always require the recorded count.
    func requiresChannelChangeForMute(_ device: InputDevice, verifiedChannels: UInt32?) throws -> Bool {
        guard let count = journal.devices[device.uid]?.channels, count != device.channels else {
            try validate(device)
            return false
        }
        guard device.channels > 0, count == verifiedChannels else { throw JournalError.incompatible }
        return true
    }

    func save(_ records: [Original]?, device: InputDevice) throws {
        try validate(device)
        try update { next in
            let uid = device.uid
            guard let records else { next.devices[uid] = nil; return }
            let old = next.devices[uid]
            next.devices[uid] = JournalDevice(disposition: old?.disposition ?? .controlled, originals: records,
                                              channels: device.channels, verifiedMuted: old?.verifiedMuted)
        }
    }

    // A new plan can start using a previously unused control. Record that
    // before the first write, retaining the old count until mute is verified.
    func prepareChannelChange(_ device: InputDevice, before: Reading, plan: [Control]) throws {
        guard var saved = journal.devices[device.uid], saved.matchesMainControls(before),
              before.writable.isSuperset(of: plan) else { throw JournalError.incompatible }
        for i in saved.originals.indices where plan.contains(saved.originals[i].control) {
            saved.originals[i].used = true
        }
        saved.verifiedMuted = false
        try update { $0.devices[device.uid] = saved }
    }

    func confirmChannelChange(_ device: InputDevice, after: Reading) throws {
        guard var saved = journal.devices[device.uid], saved.matchesMainControls(after),
              after.isSilent(channels: device.channels) else { throw JournalError.incompatible }
        saved.channels = device.channels
        saved.verifiedMuted = true
        try update { $0.devices[device.uid] = saved }
    }

    public func recordReadback(_ states: [String: AudioState]) throws {
        try update { next in
            for uid in next.devices.keys {
                next.devices[uid]?.verifiedMuted = states[uid] == .muted
            }
        }
    }
}

private enum AtomicFile {
    static func replace(_ url: URL, with data: Data, beforeRename: (() throws -> Void)?) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".recovery-\(UUID()).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw JournalError.save }
        defer {
            close(fd)
            unlink(temporary.path)
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw JournalError.save }
                offset += count
            }
        }
        guard fsync(fd) == 0 else { throw JournalError.save }
        if fcntl(fd, F_FULLFSYNC) < 0 && errno != ENOTSUP && errno != EINVAL { throw JournalError.save }
        try beforeRename?()
        guard rename(temporary.path, url.path) == 0 else { throw JournalError.save }
        // Directory sync isn't supported on all macOS file systems.
        let directory = open(folder.path, O_RDONLY | O_CLOEXEC)
        if directory >= 0 {
            _ = fsync(directory)
            close(directory)
        }
    }
}
