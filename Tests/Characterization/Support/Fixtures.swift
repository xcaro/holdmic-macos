import Foundation
import HoldMicCore
@testable import HoldMicMac

final class Fixture {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var file: URL { folder.appendingPathComponent("recovery.json") }
    let suite = UUID().uuidString
    lazy var defaults = UserDefaults(suiteName: suite)!
    let io = FakeControlIO()
    let clock = TestClock()
    func engine() throws -> Silencer { try Silencer(io: io, recoveryFile: file) }
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    let keys = FakeSystemEvents()
    let observer = FakeInventory()
    let helper = FakeWatchdog()
    var watchdog: WatchdogController!
    var audio: AudioSession!
    func prepareSession() throws {
        audio = try AudioSession(folder: folder, defaults: defaults, hardware: io,
                                 observe: { [observer] _, _ in observer }, clock: clock.read,
                                 wait: clock.advance, automatic: false)
        watchdog = WatchdogController(automatic: false, clock: clock.read, launch: helper.launch)
    }

    @MainActor
    func launch(selected: [String: String]? = ["a": "A"]) throws -> Model {
        if let selected { defaults.set(selected, forKey: "controlledInputs") }
        try prepareSession()
        let model = try Model(folder: folder, defaults: defaults, session: audio,
                              keys: keys, clock: clock.read, automatic: false, watchdog: watchdog)
        model.confirmDeselect = { true }
        model.warnLiveOnPrivacy = { _ in false }
        model.confirmRestoreAutomaticInputs = { _ in true }
        flush()
        return model
    }

    // Drain the serial writer, then all snapshots already posted to the main queue.
    func flush(_ inputs: Inventory? = nil) {
        audio.synchronize()
        if let inputs { io.inputs = inputs }
        audio.synchronize(rescan: inputs != nil)
        watchdog.synchronize()
        var done = false
        DispatchQueue.main.async { done = true }
        while !done { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}
