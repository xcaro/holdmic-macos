import AppKit
import CoreAudio
@testable import HoldMicAudio

private struct AudioClients {
    var processes: [UInt32] = []
    var inputs: [UInt32: [UInt32]] = [:]
    var idle: Set<UInt32> = []

    func read() -> MicrophoneUsage {
        MicrophoneUsage.read { property in
            if property == Property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
                return processes
            }
            guard property.selector == kAudioProcessPropertyDevices, property.scope == kAudioObjectPropertyScopeInput,
                  let devices = inputs[property.object] else { throw Failure("Missing inputs") }
            return devices
        } word: { property in
            guard property.selector == kAudioProcessPropertyIsRunningInput else { throw Failure("No PID") }
            if idle.contains(property.object) { return 0 }
            guard inputs[property.object] != nil else { throw Failure("Process exited") }
            return 1
        } string: { property in
            guard property.selector == kAudioObjectPropertyName else { throw Failure("No bundle") }
            return "Mic \(property.object)"
        }
    }
}

@MainActor
func microphoneAppsBehavior() {
    test("AppKit reserves an icon column alongside the microphone checkmark") { _ in
        _ = NSApplication.shared
        for symbol in ["mic", "mic.slash", "lock", "square.grid.2x2", "gearshape", "pause.circle",
                       "rectangle.portrait.and.arrow.right"] {
            let menu = NSMenu()
            let row = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
            row.state = .on
            menu.addItem(row)
            let width = menu.size.width
            row.setMenuSymbol(symbol)
            try check(row.image != nil && row.state == .on && menu.size.width > width)
        }
    }

    test("Only active input clients appear, grouped by device and counted once per app") { _ in
        let usage = AudioClients(processes: [11, 12, 13, 14], inputs: [11: [1, 2], 12: [1], 13: [1, 1]], idle: [14]).read()
        try check(!usage.incomplete && usage.clients.count == 3)
        let result = MicrophoneApps(usage) { client in
            let name = client.object == 13 ? "Browser" : "Meeting"
            return .init(id: name, name: name, url: nil)
        }
        try check(result.apps.map(\.name) == ["Browser", "Meeting"])
        try check(result.groups.map(\.name) == ["Mic 1", "Mic 2"])
        try check(result.groups.map { $0.apps.map(\.name) } == [["Browser", "Meeting"], ["Meeting"]])
    }

    test("A nested audio helper belongs to the enclosing application") { _ in
        let outer = URL(fileURLWithPath: "/Applications/Browser.app", isDirectory: true)
        let inner = outer.appendingPathComponent("Contents/Frameworks/Browser Helper.app/Contents/MacOS/Helper")
        try check(MicrophoneApps.App.enclosingApp(inner)?.path == outer.path)
        try check(MicrophoneApps.App.enclosingApp(outer)?.path == outer.path)
        try check(MicrophoneApps.App.enclosingApp(URL(fileURLWithPath: "/usr/bin/tool")) == nil)
    }

    test("A missing process, input or app name cannot hide the remaining clients") { _ in
        let usage = AudioClients(processes: [11, 12, 13], inputs: [11: [4], 12: []]).read()
        let result = MicrophoneApps(usage)
        try check(result.incomplete && result.apps.count == 2)
        try check(result.groups.map(\.name) == ["Unknown input", "Mic 4"])
        try check(result.groups.allSatisfy { $0.apps.map(\.name) == ["Unidentified app"] })
    }

    test("The native submenu distinguishes checking, unavailable, empty and active input") { _ in
        _ = NSApplication.shared
        let menu = MicrophoneAppsMenu()
        guard let submenu = menu.item.submenu else { throw Failure("No microphone apps submenu") }
        try check(menu.item.isEnabled && menu.item.image != nil && submenu.items.map(\.title) == ["Checking…"])
        let unavailable = MicrophoneUsage.read(objects: { _ in throw Failure("No process list") },
                                                word: { _ in 0 }, string: { _ in "" })
        menu.show(MicrophoneApps(unavailable))
        try check(submenu.items.map(\.title) == ["Microphone usage unavailable"])
        let active = AudioClients(processes: [11], inputs: [11: [1, 2]]).read()
        let usage = MicrophoneApps(active) { _ in .init(id: "example", name: "Browser", url: nil) }
        menu.show(usage)
        try check(menu.item.badge?.stringValue == "1 app")
        try check(menu.item.attributedTitle?.string.hasPrefix("In Use By") == true)
        try check(submenu.items.filter(\.isSectionHeader).map(\.title) == ["Mic 1", "Mic 2"])
        let rows = submenu.items.filter { !$0.isSectionHeader && !$0.isSeparatorItem }
        try check(rows.map(\.title) == ["Browser", "Browser"])
        try check(rows.allSatisfy { $0.image != nil && !$0.isEnabled && $0.action == nil })
        menu.show(usage)
        try check(submenu.items[1] === rows[0])
        menu.show(MicrophoneApps(AudioClients().read()))
        try check(menu.item.badge?.stringValue == "0 apps" && menu.item.title == "In Use By")
        try check(submenu.items.map(\.title) == ["No apps detected"])
        menu.reset()
        try check(menu.item.badge == nil && submenu.items.map(\.title) == ["Checking…"])
    }

    test("Closing the menu discards a pending read, reopening accepts the new scan") { _ in
        let menu = MicrophoneAppsMenu()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        menu.start {
            dispatchPrecondition(condition: .notOnQueue(.main))
            started.signal()
            release.wait()
            return AudioClients(processes: [11], inputs: [11: [1]]).read()
        }
        let first = started.wait(timeout: .now() + 2)
        menu.stop()
        menu.reset()
        release.signal()
        try check(first == .success)
        menu.start { AudioClients().read() }
        defer { menu.stop() }
        let deadline = Date().addingTimeInterval(2)
        while menu.item.badge == nil && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        try check(menu.item.badge?.stringValue == "0 apps")
    }
}
