import Foundation
import XCTest
@testable import HoldMicCore

final class FakeIO: ControlIO {
    var values = [UInt32: [Control: Float]]()
    var ignored = Set<Control>()
    var rejected = Set<Control>()
    var readOnly = Set<Control>()
    var unreadable = Set<Control>()
    var writes = [Control]()
    var accessed = Set<UInt32>()
    var beforeWrite: (() -> Void)?

    func read(_ control: Control, on device: InputDevice) throws -> Float? {
        accessed.insert(device.object)
        if unreadable.contains(control) { throw CocoaError(.fileReadUnknown) }
        return values[device.object]?[control]
    }
    func writable(_ control: Control, on device: InputDevice) -> Bool { !readOnly.contains(control) }
    func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        accessed.insert(device.object)
        beforeWrite?()
        writes.append(control)
        if rejected.contains(control) { throw CocoaError(.fileWriteUnknown) }
        if !ignored.contains(control) { values[device.object]?[control] = value }
    }
}

final class SilencerTests: XCTestCase {
    let io = FakeIO()
    let mute = Control(.mute), gain = Control(.volume)
    let inventory = Inventory(devices: [input(1)])
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var engine: Silencer!

    override func setUpWithError() throws {
        engine = try Silencer(io: io, recoveryFile: url)
        io.values[1] = [mute: 0, gain: 0.7]
    }

    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    func testOnlyPendingReadbacksCanSoftenAStatusTransition() {
        let selected: Set<String> = ["uid1"]
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: selected, target: .muted, now: 0), .muted)
        io.ignored = [mute]
        assertError(engine.reconcile(inventory, selectedUIDs: selected, target: .live, now: 1))
        XCTAssertTrue(engine.awaitingReadback)
        assertError(engine.reconcile(inventory, selectedUIDs: selected, target: .live, now: 1.012))
        XCTAssertTrue(engine.awaitingReadback)
        io.values[1]?[mute] = 0
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: selected, target: .live, now: 1.02), .live)
        XCTAssertFalse(engine.awaitingReadback)

        assertError(engine.reconcile(inventory, selectedUIDs: selected, target: .muted, now: 2))
        XCTAssertTrue(engine.awaitingReadback)
        let inputs = Inventory(devices: [input(1), input(2)])
        assertError(engine.reconcile(inputs, selectedUIDs: ["uid1", "uid2"], target: .muted, now: 2.01))
        XCTAssertFalse(engine.awaitingReadback)
        io.ignored = []
        io.rejected = [mute, gain]
        assertError(engine.reconcile(inventory, selectedUIDs: selected, target: .muted, now: 2.02))
        XCTAssertFalse(engine.awaitingReadback)
    }

    func testBlockUpgradesAnExistingMuteAndReassertsBothLayers() {
        var machine = TalkMachine(mode: .pushToTalk)
        func apply() -> AudioState {
            engine.reconcile(inventory, selectedUIDs: ["uid1"], target: machine.target)
        }
        XCTAssertEqual(apply(), .muted)
        XCTAssertEqual(io.values[1]?[gain], 0.7)
        machine.handle(.block, now: 1)
        XCTAssertEqual(apply(), .muted)
        XCTAssertEqual(engine.dualMutedUIDs, ["uid1"])
        XCTAssertEqual(io.values[1], [mute: 1, gain: 0])
        io.values[1]?[gain] = 0.8
        io.values[1]?[mute] = 0
        XCTAssertEqual(apply(), .muted)
        XCTAssertEqual(io.values[1], [mute: 1, gain: 0])
        machine.handle(.unblock, now: 2)
        XCTAssertEqual(apply(), .muted)
        XCTAssertEqual(io.values[1]?[mute], 1)
        machine.handle(.down, now: 3)
        XCTAssertEqual(apply(), .live)
        XCTAssertEqual(Array(io.writes.suffix(2)), [gain, mute])
        XCTAssertEqual(io.values[1], [mute: 0, gain: 0.7])
    }

    func testDualPreferenceIsPerInputWithSingleLayerFallback() {
        io.values[2] = [mute: 0, gain: 0.45]
        io.values[3] = [gain: 0.3]
        let all = Inventory(devices: [input(1), input(2), input(3), input(4)])
        let selected: Set<String> = ["uid1", "uid2", "uid3"]
        XCTAssertEqual(engine.reconcile(all, selectedUIDs: selected, target: .muted,
                                        dualMuteUIDs: ["uid1", "uid3", "uid4"]), .muted)
        XCTAssertEqual(engine.dualMutedUIDs, ["uid1"])
        XCTAssertEqual(io.values[2], [mute: 1, gain: 0.45])
        XCTAssertEqual(io.values[3], [gain: 0])
        XCTAssertFalse(io.accessed.contains(4))
        XCTAssertEqual(engine.reconcile(all, selectedUIDs: selected, target: .blocked), .muted)
        XCTAssertEqual(engine.dualMutedUIDs, ["uid1", "uid2"])
    }

    func testDualMuteDoesNotHideRejectedWritesOrPartialReadback() {
        io.rejected = [mute]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .blocked))
        XCTAssertEqual(io.values[1]?[gain], 0)
        io.rejected = []
        io.values[1]?[gain] = 0.001
        io.ignored = [gain]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .blocked))
        XCTAssertTrue(engine.dualMutedUIDs.isEmpty)
        XCTAssertEqual(io.values[1]?[mute], 1)
        io.unreadable = [gain]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .blocked))
    }

    func testDualMuteRestoresStereoAfterCrashAndReconnect() throws {
        let stereo = Inventory(devices: [input(1, channels: 2)])
        let left = Control(.volume, 1), right = Control(.volume, 2)
        let original: [Control: Float] = [mute: 0, left: 0.4, right: 0.8]
        io.values[1] = original
        XCTAssertEqual(engine.reconcile(stereo, selectedUIDs: ["uid1"], target: .blocked), .muted)
        XCTAssertEqual(io.values[1], [mute: 1, left: 0, right: 0])
        let restart = try Silencer(io: io, recoveryFile: url)
        _ = restart.reconcile(Inventory(devices: []), selectedUIDs: [], target: .restore)
        XCTAssertEqual(restart.pendingUIDs, ["uid1"])
        XCTAssertEqual(restart.reconcile(stereo, selectedUIDs: [], target: .restore), .disabled)
        XCTAssertEqual(io.values[1], original)
    }

    func testNativeMuteReassertionHotPlugAndCrashRestore() throws {
        io.beforeWrite = { [url] in XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)) }
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.writes, [mute])
        io.values[1]?[mute] = 0
        io.values[2] = [gain: 0.4]
        let both = Inventory(devices: [input(1), input(2)])
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(io.values[2]?[gain], 0.4)
        XCTAssertEqual(engine.pendingUIDs, ["uid1"])
        // Unplugging one mic must not hand control to another.
        let remaining = Inventory(devices: [input(2)])
        XCTAssertEqual(engine.reconcile(remaining, selectedUIDs: ["uid1"], target: .muted), .noDevice)
        XCTAssertEqual(io.values[2]?[gain], 0.4)
        XCTAssertEqual(engine.reconcile(remaining, selectedUIDs: ["uid1", "uid2"], target: .muted), .muted)
        XCTAssertEqual(io.values[2]?[gain], 0)
        let restarted = try Silencer(io: io, recoveryFile: url)
        XCTAssertEqual(restarted.reconcile(inventory, selectedUIDs: [], target: .restore, now: 0), .disabled)
        XCTAssertEqual(restarted.reconcile(inventory, selectedUIDs: [], target: .restore, now: 1), .disabled)
        XCTAssertEqual(restarted.pendingUIDs, ["uid2"])
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(restarted.reconcile(both, selectedUIDs: [], target: .restore, now: 2), .disabled)
        XCTAssertEqual(io.values[2]?[gain], 0.4)
        XCTAssertEqual(restarted.reconcile(both, selectedUIDs: [], target: .restore, now: 3), .disabled)
        XCTAssertTrue(restarted.pendingUIDs.isEmpty)
    }

    func testRejectAndIgnoredWriteFallBackWithReadback() {
        io.rejected = [mute]
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.values[1]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live), .live)
        XCTAssertEqual(io.values[1]?[gain], 0.7)
        io.rejected = []
        io.ignored = [mute]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted, now: 1))
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted, now: 2), .muted)
        XCTAssertEqual(io.values[1]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted, now: 3), .muted)
    }

    func testUnsupportedVirtualMicOnlyErrorsWhenSelected() {
        let devices = [input(2, channels: 2), input(1)]
        let external = Inventory(devices: devices)
        XCTAssertEqual(engine.reconcile(external, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(engine.reconcile(external, selectedUIDs: ["uid1"], target: .live), .live)
        XCTAssertEqual(engine.reconcile(external, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.accessed, [1])
        XCTAssertEqual(engine.pendingUIDs, ["uid1"])
        assertError(engine.reconcile(external, selectedUIDs: ["uid2"], target: .muted))
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(engine.reconcile(external, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.values[1]?[mute], 1)
    }

    func testSwitchWhileMutedRestoresOldMicAndReleasesIt() {
        let devices = [input(1), input(2)]
        io.values[2] = [gain: 0.6]
        let both = Inventory(devices: devices)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid2"], target: .muted, now: 0), .muted)
        XCTAssertEqual(io.values[2]?[gain], 0)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid1"], target: .muted, now: 1), .muted)
        XCTAssertEqual(io.values[2]?[gain], 0.6)
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid1"], target: .muted, now: 2), .muted)
        XCTAssertEqual(engine.pendingUIDs, ["uid1"])
        io.values[2]?[gain] = 0.3
        io.accessed.removeAll()
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid1"], target: .live, now: 3), .live)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: [], target: .restore, now: 4), .disabled)
        XCTAssertEqual(io.accessed, [1])
        XCTAssertEqual(io.values[2]?[gain], 0.3)
    }

    func testSwitchWhileLiveAndReplugOfOldMic() {
        io.values[2] = [mute: 1]
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(engine.reconcile(Inventory(devices: []), selectedUIDs: ["uid1"], target: .live), .noDevice)
        let usb = Inventory(devices: [input(2)])
        XCTAssertEqual(engine.reconcile(usb, selectedUIDs: ["uid2"], target: .live), .live)
        XCTAssertEqual(io.values[2]?[mute], 0)
        let both = Inventory(devices: [input(2), input(1)])
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid2"], target: .muted), .muted)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(io.values[2]?[mute], 1)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid2"], target: .live), .live)
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: [], target: .restore), .disabled)
        XCTAssertEqual(io.values[2]?[mute], 1)
    }

    func testEmptySelectionDoesNotSilenceFirstInput() {
        let missing = Inventory(devices: [input(1)])
        XCTAssertEqual(engine.reconcile(missing, selectedUIDs: [], target: .muted), .idle)
        XCTAssertEqual(engine.reconcile(Inventory(devices: []), selectedUIDs: [], target: .live), .idle)
        XCTAssertTrue(io.accessed.isEmpty)
    }

    func testClearingLastSelectionWhileLiveRestoresMicAndShowsIdle() {
        io.values[1]?[mute] = 1
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live), .live)
        XCTAssertEqual(io.values[1]?[mute], 0)
        let observed = engine.reconcile(inventory, selectedUIDs: [], target: .live)
        XCTAssertEqual(Indicator(intent: .live, observed: observed), .idle)
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertTrue(engine.deviceStates.isEmpty)
    }

    func testMultipleMicsUseIndependentControlsAndRestoreOnLastDeselect() {
        let inputs = Inventory(devices: [input(3, supportsControl: false), input(1), input(2)])
        io.values[2] = [gain: 0.4]
        let both: Set<String> = ["uid1", "uid2"]
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: both, target: .muted, now: 0), .muted)
        XCTAssertEqual(engine.deviceStates, ["uid1": .muted, "uid2": .muted])
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(io.values[2]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: both, target: .live, now: 1), .live)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(io.values[2]?[gain], 0.4)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: both, target: .muted, now: 2), .muted)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: ["uid2"], target: .muted, now: 3), .muted)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(io.values[2]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: [], target: .muted, now: 4), .idle)
        XCTAssertEqual(io.values[2]?[gain], 0.4)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: [], target: .muted, now: 5), .idle)
        XCTAssertTrue(engine.pendingUIDs.isEmpty)
        XCTAssertEqual(io.accessed, [1, 2])
    }

    func testFailedMicDoesNotStopOtherMicsOrReportGroupSuccess() {
        let inputs = Inventory(devices: [input(2), input(1)])
        let both: Set<String> = ["uid1", "uid2"]
        assertError(engine.reconcile(inputs, selectedUIDs: both, target: .muted))
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(engine.deviceStates["uid1"], .muted)
        guard case .error(let errors) = engine.deviceStates["uid2"] else { return XCTFail("Missing failure") }
        XCTAssertTrue(errors.first?.contains("Mic 2") == true)
        io.values[2] = [gain: 0]
        assertError(engine.reconcile(inputs, selectedUIDs: both, target: .live))
        XCTAssertEqual(engine.deviceStates["uid1"], .live)
        XCTAssertEqual(io.values[2]?[gain], 0)
    }

    func testMuteFallbackIsIndependentPerDevice() {
        let inputs = Inventory(devices: [input(1), input(2)])
        let both: Set<String> = ["uid1", "uid2"]
        io.values[2] = [gain: 0.5]
        io.ignored = [mute]
        assertError(engine.reconcile(inputs, selectedUIDs: both, target: .muted, now: 0))
        XCTAssertEqual(io.values[1]?[gain], 0.7)
        XCTAssertEqual(io.values[2]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: both, target: .muted, now: 0.3), .muted)
        XCTAssertEqual(io.values[1]?[gain], 0)
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: both, target: .live, now: 1), .live)
        XCTAssertEqual(io.values[1]?[gain], 0.7)
        XCTAssertEqual(io.values[2]?[gain], 0.5)
    }

    func testReconnectUsesUIDAndDoesNotOverrideExternalMuteOnOtherLiveMic() {
        let selected: Set<String> = ["uid1", "uid2"]
        let inputs = Inventory(devices: [input(1), input(2)])
        io.values[2] = [gain: 0.6]
        XCTAssertEqual(engine.reconcile(inputs, selectedUIDs: selected, target: .muted), .muted)
        let partial = Inventory(devices: [input(1)], issues: ["Incomplete scan"])
        assertError(engine.reconcile(partial, selectedUIDs: selected, target: .muted))
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: selected, target: .live), .live)
        io.values[1]?[mute] = 1
        let reconnected = InputDevice(object: 22, uid: "uid2", name: "USB", channels: 1, supportsControl: true)
        io.values[22] = [gain: 0]
        let later = Inventory(devices: [reconnected, input(1)])
        assertError(engine.reconcile(later, selectedUIDs: selected, target: .live))
        XCTAssertEqual(io.values[22]?[gain], 0.6)
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(engine.deviceStates["uid2"], .live)
    }

    func testOldRestoreFailureDoesNotHideCurrentMicState() {
        io.values[2] = [gain: 0.5]
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        io.ignored = [mute]
        let usb = Inventory(devices: [input(1), input(2)])
        XCTAssertEqual(engine.reconcile(usb, selectedUIDs: ["uid2"], target: .muted), .muted)
        XCTAssertEqual(io.values[2]?[gain], 0)
        XCTAssertEqual(engine.restoreIssues.count, 1)
        XCTAssertTrue(engine.restoreIssues[0].contains("Mic 1"))
        io.ignored = []
        XCTAssertEqual(engine.reconcile(usb, selectedUIDs: ["uid2"], target: .live), .live)
        XCTAssertTrue(engine.restoreIssues.isEmpty)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(io.values[2]?[gain], 0.5)
    }

    func testPartialSupportOfSelectedMicNeverShowsMuted() {
        let both = Inventory(devices: [input(2, channels: 2), input(1)])
        io.values[2] = [Control(.mute, 1): 0]
        assertError(engine.reconcile(both, selectedUIDs: ["uid2"], target: .muted))
        XCTAssertEqual(io.values[1]?[mute], 0)
        io.values[2]?[Control(.volume, 2)] = 0.3
        XCTAssertEqual(engine.reconcile(both, selectedUIDs: ["uid2"], target: .muted), .muted)
        XCTAssertEqual(io.values[2]?[Control(.mute, 1)], 1)
        XCTAssertEqual(io.values[2]?[Control(.volume, 2)], 0)
    }

    func testIgnoredZeroReadOnlyAndNoDevices() {
        io.readOnly = [mute]
        io.ignored = [gain]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted))
        io.readOnly = [mute, gain]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted))
        XCTAssertEqual(engine.reconcile(Inventory(devices: []), selectedUIDs: ["uid1"], target: .muted), .noDevice)
    }

    func testLiveReflectsRealityAndPreservesOriginalMuteOnDisable() {
        io.values[1]?[mute] = 1
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live), .live)
        io.values[1]?[mute] = 1
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live))
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: [], target: .restore), .disabled)
        XCTAssertEqual(io.values[1]?[mute], 1)
    }

    func testUnwritableOrCorruptJournalFailsBeforeMutation() throws {
        try Data("invalid".utf8).write(to: url)
        XCTAssertThrowsError(try Silencer(io: io, recoveryFile: url))
        let child = url.appendingPathComponent("missing/log")
        XCTAssertThrowsError(try Silencer(io: io, recoveryFile: child))
        try FileManager.default.removeItem(at: url)
        let nested = try Silencer(io: io, recoveryFile: child)
        try Data().write(to: url)
        assertError(nested.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted))
        XCTAssertTrue(io.writes.isEmpty)
    }

    func testFailedRestoreKeepsLog() {
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        io.ignored = [mute]
        assertError(engine.reconcile(inventory, selectedUIDs: [], target: .restore))
        XCTAssertEqual(engine.pendingUIDs, ["uid1"])
    }

    func testVolumeSnapshotSurvivesGainChangeAndReassignedObjectID() throws {
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        io.values[1]?[gain] = 0.25
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live), .live)
        XCTAssertEqual(io.values[1]?[gain], 0.25)
        let newObject = InputDevice(object: 21, uid: "uid1", name: "Reconnected", channels: 1, supportsControl: true)
        io.values[21] = io.values[1]
        let restart = try Silencer(io: io, recoveryFile: url)
        let reconnected = Inventory(devices: [newObject])
        XCTAssertEqual(restart.reconcile(reconnected, selectedUIDs: [], target: .restore), .disabled)
        XCTAssertEqual(io.values[21]?[gain], 0.7)
        XCTAssertEqual(io.values[1]?[gain], 0.25)
    }

    func testReadFailureCannotConfirmStateAndNeverGuessesGain() {
        io.unreadable = [gain, mute]
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted))
        XCTAssertTrue(engine.pendingUIDs.isEmpty)
        XCTAssertTrue(io.writes.isEmpty)
        io.unreadable = []
        io.values[1] = [gain: 0]
        XCTAssertEqual(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .muted), .muted)
        assertError(engine.reconcile(inventory, selectedUIDs: ["uid1"], target: .live))
        XCTAssertEqual(io.values[1]?[gain], 0)
    }

    func testEveryChannelMustReadBackZeroAndOriginalLevelsAreIndependent() {
        let stereo = Inventory(devices: [input(1, channels: 2)])
        let left = Control(.volume, 1), right = Control(.volume, 2)
        io.values[1] = [left: 0.4, right: 0.8]
        io.ignored = [right]
        assertError(engine.reconcile(stereo, selectedUIDs: ["uid1"], target: .muted))
        io.ignored = []
        XCTAssertEqual(engine.reconcile(stereo, selectedUIDs: ["uid1"], target: .muted), .muted)
        XCTAssertEqual(io.values[1], [left: 0, right: 0])
        XCTAssertEqual(engine.reconcile(stereo, selectedUIDs: ["uid1"], target: .live), .live)
        XCTAssertEqual(io.values[1], [left: 0.4, right: 0.8])
    }

    private func assertError(_ state: AudioState, file: StaticString = #filePath, line: UInt = #line) {
        guard case .error = state else { return XCTFail("Expected error, got \(state)", file: file, line: line) }
    }
}
