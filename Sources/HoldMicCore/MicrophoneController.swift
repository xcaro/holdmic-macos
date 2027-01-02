import Foundation

/// Performs and verifies one input operation at a time on the audio queue.
final class MicrophoneController {
    private static let unmuteExpired = "Unmute request expired"
    private static let unmuteUnconfirmed = "Cannot confirm the microphone is unmuted"
    private let io: ControlIO
    private let log: RecoveryStore
    private var lastWrite: [String: TimeInterval] = [:]
    private(set) var dualMutedUIDs: Set<String> = []
    private(set) var recoveryWarnings: [String: String] = [:]

    init(io: ControlIO, log: RecoveryStore) {
        self.io = io
        self.log = log
    }

    func beginAudit() { dualMutedUIDs = [] }

    struct Attempt {
        let object: UInt32
        let channels: UInt32
        let target: Target
        var failedSince: TimeInterval?
        var confirmedPlan: [Control]?
        // Last count actually muted on this connection. Failed attempts and
        // changes of target must not establish a new baseline.
        var verifiedChannels: UInt32?
    }

    func apply(_ device: InputDevice, target: Target, dualMuteUIDs: Set<String>,
               prior: Attempt?, attempt: inout Attempt, now: TimeInterval,
               mayOpen: (InputDevice) -> Bool) throws -> AudioState {
        let uid = device.uid
        let changed = prior?.object != device.object || prior?.channels != device.channels
        if let prior, prior.object == device.object {
            if !changed && prior.target == target { attempt = prior }
            else { attempt.verifiedChannels = prior.verifiedChannels }
        }
        if target == .muted || target == .blocked {
            let force = prior?.target == .live || (changed && log.entries[uid] != nil)
            let dual = target == .blocked || dualMuteUIDs.contains(uid)
            try mute(device, now: now, force: force, dual: dual, attempt: &attempt)
            attempt.verifiedChannels = device.channels
            return .muted
        } else {
            try log.validate(device)
            let before = Reading(device, io: io)
            if prior?.target != .live || changed {
                guard mayOpen(device) else { throw ControlFailure(Self.unmuteExpired) }
                try open(device, before, now: now, mayOpen: mayOpen)
            }
            // Respect an external mute after unmuting.
            let after = Reading(device, io: io)
            guard !after.plans(channels: device.channels).isEmpty, after.failures.isEmpty else {
                throw ControlFailure(Self.unmuteUnconfirmed)
            }
            if after.isSilent(channels: device.channels) {
                // Gain and mute can generate separate notifications for one write.
                let recentWrite = lastWrite[uid].map { now - $0 < 0.2 } ?? false
                throw ControlFailure(Self.unmuteUnconfirmed, awaitingReadback: recentWrite && before.failures.isEmpty)
            }
            return .live
        }
    }

    private func capture(_ device: InputDevice, _ before: Reading, plan: [Control]) throws {
        // Mute and gain may be coupled. Only the first reading predates our writes.
        var saved: [Original]
        if let existing = log.entries[device.uid] {
            saved = existing
        } else {
            recoveryWarnings[device.uid] = nil
            saved = try before.writable.map { key in
                guard let value = before.values[key] else { throw ControlFailure("Missing original value") }
                return Original(control: key, value: value, used: false)
            }
        }
        warnIfMissingOriginals(device, before, saved)
        for i in saved.indices where plan.contains(saved[i].control) { saved[i].used = true }
        try log.save(saved, device: device)
    }

    private func warnIfMissingOriginals(_ device: InputDevice, _ reading: Reading, _ saved: [Original]) {
        let missing = reading.writable.union(reading.failures.map(\.control)).subtracting(saved.map(\.control))
        guard !missing.isEmpty else { return }
        let setting = missing.contains { $0.kind == .volume } ? "gain" : "mute setting"
        recoveryWarnings[device.uid] = "\(device.name) — Original \(setting) unavailable. HoldMic can’t restore it."
    }

    private func open(_ device: InputDevice, _ before: Reading, now: TimeInterval,
                      mayOpen: (InputDevice) -> Bool) throws {
        // A selected mic may reconnect while the talk key is down.
        // Capture it before lifting any native mute, never raise zero gain.
        if log.entries[device.uid] == nil {
            guard let plan = before.plans(channels: device.channels).first else {
                throw ControlFailure(Self.unmuteUnconfirmed)
            }
            let muted = plan.filter { $0.kind == .mute && before.values[$0] == 1 }
            if muted.isEmpty { return }
            try capture(device, before, plan: muted)
        }
        try applyOriginals(device, before, live: true, now: now, force: true, mayOpen: mayOpen)
    }

    func emergencyMute(_ device: InputDevice, dual: Bool, now: TimeInterval, attempt: inout Attempt) throws {
        try mute(device, now: now, force: false, dual: dual, attempt: &attempt)
    }

    private func mute(_ device: InputDevice, now: TimeInterval, force: Bool,
                      dual: Bool, attempt: inout Attempt) throws {
        let uid = device.uid
        let changingChannels = try log.requiresChannelChangeForMute(device, verifiedChannels: attempt.verifiedChannels)
        let before = Reading(device, io: io)
        var plans = before.plans(channels: device.channels)
        // Each layer must independently cover the entire input. A mixed
        // channel plan still counts as a single layer.
        let native = plans.filter { $0.allSatisfy { $0.kind == .mute } }
        let gains = plans.filter { $0.allSatisfy { $0.kind == .volume } }
        let useBoth = dual && !native.isEmpty && !gains.isEmpty
        if useBoth {
            plans = native.flatMap { mutes in gains.map { mutes + $0 } }
        }
        if let working = attempt.confirmedPlan, let index = plans.firstIndex(of: working) {
            plans.remove(at: index)
            plans.insert(working, at: 0)
        }
        guard !plans.isEmpty else {
            throw ControlFailure(before.failures.first?.reason ?? "No writable mute or volume covering all channels")
        }
        var reason = useBoth ? "Dual mute unconfirmed" : "Mute unconfirmed"
        for (index, plan) in plans.enumerated() {
            // A failed write can change coupled controls. Recheck both their
            // availability and their values before a fallback on a new layout.
            let current = changingChannels && index > 0 ? Reading(device, io: io) : before
            if changingChannels {
                try log.prepareChannelChange(device, before: current, plan: plan)
            } else {
                try capture(device, before, plan: plan)
            }
            var rejected = false
            for key in plan where force || current.values[key] != key.silent {
                try log.verifyFile()
                do {
                    try io.write(key.silent, to: key, on: device)
                    lastWrite[uid] = now
                } catch {
                    // A rejected mute must not prevent a gain write.
                    reason = error.localizedDescription
                    rejected = true
                }
            }
            if rejected { continue }
            let after = Reading(device, io: io)
            if plan.allSatisfy({ after.values[$0] == $0.silent }) {
                if dual && !useBoth && !before.failures.isEmpty { throw ControlFailure("Dual mute unconfirmed") }
                if changingChannels { try log.confirmChannelChange(device, after: after) }
                if useBoth { dualMutedUIDs.insert(uid) }
                attempt.failedSince = nil
                attempt.confirmedPlan = plan
                return
            }
            // A successful set can be asynchronous. Give HAL time to publish
            // the change before attempting a different control.
            let start = attempt.failedSince ?? now
            attempt.failedSince = start
            if now - start < 0.2 {
                throw ControlFailure(reason, awaitingReadback: after.failures.isEmpty && before.failures.isEmpty)
            }
        }
        throw ControlFailure(reason)
    }

    private func applyOriginals(_ device: InputDevice, _ before: Reading, live: Bool,
                                now: TimeInterval, force: Bool,
                                mayOpen: (InputDevice) -> Bool = { _ in true }) throws {
        var failures = [String]()
        // Restore gain before clearing a mute. Never manufacture nonzero gain.
        let entries = log.entries[device.uid] ?? []
        guard entries.allSatisfy({ before.values[$0.control] != nil }) else { throw JournalError.incompatible }
        for entry in entries.sorted(by: { $0.control.kind == .volume && $1.control.kind == .mute }) {
            if live && !entry.used { continue }
            let key = entry.control
            let value = live && key.kind == .mute ? 0 : entry.value
            if before.values[key] == value && !(force && entry.used) { continue }
            guard before.writable.contains(key) else {
                if before.values[key] != value { failures.append("Cannot restore \(key.kind)") }
                continue
            }
            // Reconnect admission may itself query HAL. Verify the journal
            // after that round trip, immediately before the write.
            guard mayOpen(device) else { throw ControlFailure(Self.unmuteExpired) }
            try log.verifyFile()
            do {
                try io.write(value, to: key, on: device)
                lastWrite[device.uid] = now
            } catch {
                if before.values[key] != value { failures.append(error.localizedDescription) }
            }
        }
        if let first = failures.first { throw ControlFailure(first) }
    }

    func restore(_ device: InputDevice, now: TimeInterval, force: Bool) throws {
        try log.validate(device)
        let before = Reading(device, io: io)
        let uid = device.uid
        guard let saved = log.entries[uid] else { return }
        warnIfMissingOriginals(device, before, saved)
        try applyOriginals(device, before, live: false, now: now, force: force)
        let after = Reading(device, io: io)
        guard saved.allSatisfy({ after.values[$0.control] == $0.value }) else {
            throw ControlFailure("Restore unconfirmed")
        }
        // Wait for a second audit after a write before dropping crash recovery.
        if let written = lastWrite[uid], now - written < 0.1 { return }
        try log.save(nil, device: device)
        lastWrite[uid] = nil
    }
}

struct ControlFailure: LocalizedError {
    let errorDescription: String?
    let awaitingReadback: Bool
    init(_ text: String, awaitingReadback: Bool = false) {
        errorDescription = text
        self.awaitingReadback = awaitingReadback
    }
}
