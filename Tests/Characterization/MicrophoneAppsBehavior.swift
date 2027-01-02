import AppKit
import CoreAudio
@testable import HoldMicAudio

private struct AudioClients {
    var processes: [UInt32] = []
    var inputs: [UInt32: [UInt32]] = [:]
    var idle: Set<UInt32> = []

    func read(channels: (Property) throws -> UInt32 = { _ in 1 }) -> MicrophoneUsage {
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
        } channels: { try channels($0) }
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

    test("Playback-only headphones do not appear as microphones for a recording app") { _ in
        let devices = AudioClients(processes: [11, 12], inputs: [11: [1, 2], 12: [2, 3]])
        var reads = [UInt32: Int]()
        let usage = devices.read { property in
            guard property.selector == kAudioDevicePropertyStreamConfiguration,
                  property.scope == kAudioObjectPropertyScopeInput else { throw Failure("Wrong channel scope") }
            reads[property.object, default: 0] += 1
            return property.object == 2 ? 0 : 1
        }
        try check(!usage.incomplete && reads == [1: 1, 2: 1, 3: 1])
        try check(usage.clients.map(\.inputs) == [[1], [3]])
        try check(MicrophoneApps(usage).groups.map(\.name) == ["Mic 1", "Mic 3"])
        let changed = devices.read()
        try check(changed.clients.map(\.inputs) == [[1, 2], [2, 3]])
    }

    test("Unverified device lists keep the active client and flag missing input details") { _ in
        let partial = AudioClients(processes: [11], inputs: [11: [1, 2]]).read { property in
            if property.object == 2 { throw Failure("Input disappeared") }
            return 1
        }
        try check(partial.incomplete && partial.clients.map(\.inputs) == [[1]])
        let outputOnly = AudioClients(processes: [12], inputs: [12: [3]]).read { _ in 0 }
        let result = MicrophoneApps(outputOnly)
        try check(result.incomplete && result.apps.count == 1 && result.groups.map(\.name) == ["Unknown input"])
    }

    test("A nested audio helper belongs to the enclosing application") { _ in
        let outer = URL(fileURLWithPath: "/Applications/Browser.app", isDirectory: true)
        let inner = outer.appendingPathComponent("Contents/Frameworks/Browser Helper.app/Contents/MacOS/Helper")
        try check(MicrophoneApps.App.enclosingApp(inner)?.path == outer.path)
        try check(MicrophoneApps.App.enclosingApp(outer)?.path == outer.path)
        try check(MicrophoneApps.App.enclosingApp(URL(fileURLWithPath: "/usr/bin/tool")) == nil)
    }

    test("Detached extensions match one running host by the full name supplied by macOS") { _ in
        typealias App = MicrophoneApps.App
        let settings = App(id: "settings", name: "System Settings", url: URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        let editor = App(id: "editor", name: "Editor (Beta)", url: URL(fileURLWithPath: "/Applications/Editor.app"))
        let apps: [pid_t: App] = [10: settings, 11: editor]
        func host(_ name: String, _ path: String, in running: [pid_t: App] = apps) -> App? {
            App.host(pid: 20, bundleID: "unrelated.service", name: name, location: URL(fileURLWithPath: path),
                     apps: running, parent: { _ in 1 })
        }
        let panel = "/System/Library/ExtensionKit/Extensions/Sound.appex"
        try check(host("Sound (System Settings)", panel) == settings)
        try check(host("Record (Editor (Beta))", "/Library/Extensions/Record.appex") == editor)
        try check(host("Record (System Settings)", "/Library/Services/Record.xpc") == settings)
        try check(host("音声（System Settings）", panel) == settings)
        try check(host("Sound (System Settings)", "/usr/local/bin/record") == nil)
        try check(host("Sound (Settings)", panel) == nil)
        try check(host("Sound (System Settings)", panel, in: [:]) == nil)
        let duplicate = App(id: "another", name: settings.name, url: nil)
        try check(host("Sound (System Settings)", panel, in: [10: settings, 12: duplicate]) == nil)
    }

    test("Audio helpers match an exact app, a helper bundle or a verifiable ancestor") { _ in
        typealias App = MicrophoneApps.App
        let app = App(id: "org.demo.browser", name: "Browser", url: nil)
        let apps: [pid_t: App] = [10: app]
        func host(_ id: String?, pid: pid_t = 20, path: String? = nil, parents: [pid_t: pid_t] = [:]) -> App? {
            App.host(pid: pid, bundleID: id, name: nil, location: path.map { URL(fileURLWithPath: $0) },
                     apps: apps, parent: { parents[$0] })
        }
        try check(host(nil, pid: 10) == app)
        try check(host("org.demo.browser") == app)
        try check(host("org.demo.browser.helper.renderer") == app)
        try check(host("org.demo.browser.helperFake") == nil)
        try check(host(nil, parents: [20: 21, 21: 10]) == app)
        try check(host(nil, path: "/Library/Record.xpc/Contents/MacOS/Record", parents: [20: 10]) == app)
        try check(host(nil, path: "/usr/bin/recorder", parents: [20: 10]) == nil)
        try check(host(nil, parents: [20: 21, 21: 20]) == nil)
        try check(host(nil, parents: [20: 1, 1: 10]) == nil)
    }

    test("WebKit media helpers resolve to a unique host in the user's language") { _ in
        typealias App = MicrophoneApps.App
        let safari = App(id: "com.apple.Safari", name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))
        let preview = App(id: "preview", name: "Safari Technology Preview", url: nil)
        let duplicate = App(id: "other", name: "Safari", url: nil)
        func host(_ name: String, apps: [App] = [safari, preview]) -> App? {
            App.webKitHost(bundleID: "com.apple.WebKit.GPU", name: name, candidates: apps) { _ in
                "Đồ họa và phương tiện %@"
            }
        }
        try check(host("Safari Graphics and Media") == safari)
        try check(host("Safari Technology Preview Graphics and Media") == preview)
        try check(host("Đồ họa và phương tiện Safari") == safari)
        try check(host("Another App Graphics and Media") == nil)
        try check(host("Safari Graphics and Media", apps: [safari, duplicate]) == nil)
        try check(App.webKitHost(bundleID: "other", name: "Safari Graphics and Media", candidates: [safari]) == nil)
        try check(App.webKitHost(bundleID: "com.apple.WebKit.Networking", name: "Safari Networking",
                                 candidates: [safari]) == safari)
    }

    test("WebKit hosts are counted separately and each host's helpers are grouped once per mic") { _ in
        typealias App = MicrophoneApps.App
        let apps = [App(id: "browser", name: "Browser", url: nil), App(id: "meet", name: "Meet", url: nil)]
        let usage = AudioClients(processes: [11, 12, 13], inputs: [11: [1], 12: [2], 13: [1, 2]]).read()
        let result = MicrophoneApps(usage) { client in
            let service = client.object == 13 ? "com.apple.WebKit.WebContent.EnhancedSecurity" : "com.apple.WebKit.GPU"
            let name: String
            switch client.object {
            case 11: name = "Browser Graphics and Media"
            case 12: name = "Meet Graphics and Media"
            default: name = "Browser Web Content"
            }
            return App.webKitHost(bundleID: service, name: name, candidates: apps)
                ?? App(id: "unknown", name: "Unknown", url: nil)
        }
        try check(result.apps == apps)
        try check(result.groups.map(\.apps) == [[apps[0]], apps])
    }

    test("An unresolved shared WebKit ID does not merge separate clients or assume Safari") { _ in
        let usage = MicrophoneUsage.read { property in
            property.selector == kAudioHardwarePropertyProcessObjectList ? [11, 12] : [1]
        } word: { property in
            guard property.selector == kAudioProcessPropertyIsRunningInput else { throw Failure("No PID") }
            return 1
        } string: { property in
            property.selector == kAudioProcessPropertyBundleID ? "com.apple.WebKit.GPU" : "Mic"
        } channels: { _ in 1 }
        let apps = MicrophoneApps(usage).apps
        try check(apps.count == 2 && apps.allSatisfy { $0.url == nil && $0.name == "com.apple.WebKit.GPU" })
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
                                                word: { _ in 0 }, string: { _ in "" }, channels: { _ in 0 })
        menu.show(MicrophoneApps(unavailable))
        try check(submenu.items.map(\.title) == ["Microphone usage unavailable"])
        try check(menu.item.badge?.stringValue == "Unavailable")
        let partial = AudioClients(processes: [11, 12], inputs: [11: [1]]).read()
        menu.show(MicrophoneApps(partial))
        try check(menu.item.badge?.stringValue == "1+" && menu.item.accessibilityLabel() == "In Use By, 1+")
        try check(submenu.items.last?.title == "Some usage details are unavailable")
        let active = AudioClients(processes: [11], inputs: [11: [1, 2]]).read()
        let usage = MicrophoneApps(active) { _ in .init(id: "example", name: "Browser", url: nil) }
        menu.show(usage)
        try check(menu.item.badge?.stringValue == "1 app")
        try check(menu.item.title == "In Use By" && menu.item.accessibilityLabel() == "In Use By, 1 app")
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

    test("In Use By keeps app icons next to the count and clear of the arrow as the menu resizes") { _ in
        _ = NSApplication.shared
        let menu = MicrophoneAppsMenu()
        guard let row = menu.item.view else { throw Failure("Missing In Use By row") }
        try check(row.autoresizingMask.contains(.width))
        for count in [1, 3, 12, 0] {
            let ids = Array(UInt32(1)..<UInt32(count + 1))
            let inputs = Dictionary(uniqueKeysWithValues: ids.map { ($0, [UInt32(1)]) })
            let active = AudioClients(processes: ids, inputs: inputs).read()
            menu.show(MicrophoneApps(active) { .init(id: "\($0.object)", name: "App \($0.object)", url: nil) })
            let summary = count == 1 ? "1 app" : "\(count) apps"
            let labels = row.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
            guard let title = labels.first(where: { $0.stringValue == "In Use By" }),
                  let badge = labels.first(where: { $0.stringValue == summary }) else {
                throw Failure("Missing title or app count")
            }
            for width: CGFloat in [310, 420, 280, 310] {
                row.setFrameSize(NSSize(width: width, height: row.frame.height))
                row.layoutSubtreeIfNeeded()
                let images = row.subviews.compactMap { $0 as? NSImageView }.filter { !$0.isHidden }
                    .sorted { $0.frame.minX < $1.frame.minX }
                try check(images.count == 2 + min(count, 3))
                guard let arrow = images.last else { throw Failure("Missing submenu arrow") }
                try check(images.first?.image === menu.item.image)
                try check((8...12).contains(arrow.frame.minX - badge.frame.maxX))
                try check((0...24).contains(width - arrow.frame.maxX))
                try check(badge.frame.width >= badge.intrinsicContentSize.width)
                let icons = images.dropFirst().dropLast()
                if let first = icons.first, let last = icons.last {
                    try check(first.frame.minX >= title.frame.maxX + 8)
                    try check((4...8).contains(badge.frame.minX - last.frame.maxX))
                }
            }
        }
        menu.reset()
        try check(row.subviews.compactMap { $0 as? NSTextField }
            .filter { !$0.isHidden }.map(\.stringValue) == ["In Use By"])
    }

    test("In Use By shows full-contrast labels and icons without making apps actionable") { _ in
        _ = NSApplication.shared
        let menu = MicrophoneAppsMenu()
        let active = AudioClients(processes: [11], inputs: [11: [1]]).read()
        menu.show(MicrophoneApps(active) { _ in .init(id: "example", name: "Browser", url: nil) })
        guard let heading = menu.item.submenu?.items.first, heading.isSectionHeader,
              let name = heading.view?.subviews.compactMap({ $0 as? NSTextField }).first else {
            throw Failure("Microphone name uses the dimmed section header renderer")
        }
        try check(name.stringValue == "Mic 1" && name.isEnabled && name.textColor == .labelColor)
        try check(!name.isEditable && !name.isSelectable && heading.action == nil && !heading.isEnabled)
        guard let submenu = menu.item.submenu, let row = submenu.items.last,
              let view = row.view, let label = view.subviews.compactMap({ $0 as? NSTextField }).first,
              let icon = view.subviews.compactMap({ $0 as? NSImageView }).first else {
            throw Failure("App name and icon use the dimmed menu command renderer")
        }
        try check(row.action == nil && !row.isEnabled)
        try check(label.stringValue == "Browser" && label.isEnabled && label.textColor == .labelColor)
        try check(!label.isEditable && !label.isSelectable && icon.isEnabled && icon.image === row.image)
        try check(view.alphaValue == 1 && label.alphaValue == 1 && icon.alphaValue == 1)
        try check(view.frame.height >= 18 && view.frame.width >= label.intrinsicContentSize.width + 18)
        menu.show(MicrophoneApps(AudioClients().read()))
        let message = submenu.items.first?.view?.subviews.compactMap { $0 as? NSTextField }.first
        try check(message?.stringValue == "No apps detected" && message?.textColor == .labelColor)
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
