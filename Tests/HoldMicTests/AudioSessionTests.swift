import AppKit
import XCTest
import HoldMicCore
import HoldMicMac
@testable import HoldMic

final class AudioSessionTests: XCTestCase {
    func testMixedSelectionNamesTheUnmutedAndMutedMicrophones() {
        var snapshot = Snapshot()
        let devices = ["A", "B", "C"].enumerated().map { index, name in
            InputDevice(object: UInt32(index + 1), uid: name, name: name, channels: 1, supportsControl: true)
        }
        snapshot.inventory = Inventory(devices: devices)
        snapshot.selection.includeControllableInputs(in: snapshot.inventory)
        snapshot.deviceStates = ["A": .live, "B": .muted, "C": .muted]
        XCTAssertEqual(snapshot.selectionSummary, "1 Unmuted · 2 Muted")
        XCTAssertEqual(snapshot.microphones.map(\.detail), ["Unmuted", "Muted", "Muted"])
        snapshot.deviceStates["A"] = .muted
        XCTAssertNil(snapshot.mixedSummary)
    }

    @MainActor
    func testPrivacyWarningListsUnmutedInputsAndOffersOnlyKeepOrMute() {
        _ = NSApplication.shared
        let live = ["Built-in Mic", "USB Mic"].enumerated().map { index, name in
            InputDevice(object: UInt32(index + 1), uid: name, name: name, channels: 1, supportsControl: true)
        }
        let alert = Model.privacyLiveAlert(for: live)
        XCTAssertEqual(alert.alertStyle, .warning)
        XCTAssertEqual(alert.messageText, "Microphones are still unmuted")
        XCTAssertEqual(Model.privacyLiveAlert(for: [live[0]]).messageText, "A microphone is still unmuted")
        XCTAssertEqual(alert.buttons.map(\.title), ["OK", "Mute All"])
        XCTAssertTrue(live.allSatisfy { alert.informativeText.contains($0.name) })
        XCTAssertTrue(alert.informativeText.contains("keep Built-in Mic, USB Mic unmuted"))
    }

    // Exercise real HAL enumeration, listener registration and queue handoff
    // without selecting any input, starting capture, or changing controls.
    func testPassiveSessionWithEmptyJournal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["system-input", "old-fallback"], forKey: "inputPriority")
        let session = try AudioSession(folder: folder, defaults: defaults)
        XCTAssertFalse(session.needsRecovery)
        let received = expectation(description: "Initial inventory")
        session.start(target: .restore) { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(result.selection.uids.isEmpty)
            XCTAssertEqual(result.pendingRestores, 0)
            XCTAssertTrue(result.restoreIssues.isEmpty)
            XCTAssertEqual(result.audio, result.inventory.issues.isEmpty ? .disabled : .error(result.inventory.issues))
            received.fulfill()
        }
        wait(for: [received], timeout: 5)
        session.stopAndRestore()
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testOfflineSelectionIsLoadedAndLastDeselectPersistsWhileDisabled() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["offline": "USB microphone"], forKey: "controlledInputs")
        defaults.set(["offline", "stale"], forKey: "dualMuteInputs")
        let session = try AudioSession(folder: folder, defaults: defaults)
        let changed = expectation(description: "Selection cleared")
        var loaded = false
        session.start(target: .restore) { snapshot in
            if !loaded {
                XCTAssertEqual(snapshot.selection.names, ["offline": "USB microphone"])
                XCTAssertEqual(snapshot.dualMuteUIDs, ["offline"])
                loaded = true
                session.setControlled("offline", false)
            } else if snapshot.selection.uids.isEmpty {
                changed.fulfill()
            }
        }
        wait(for: [changed], timeout: 5)
        session.stopAndRestore()
        XCTAssertEqual(defaults.dictionary(forKey: "controlledInputs")?.count, 0)
        XCTAssertEqual(defaults.stringArray(forKey: "dualMuteInputs"), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }
}
