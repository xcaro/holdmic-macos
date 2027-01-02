import AppKit
import HoldMicAudio

struct MicrophoneApps: Equatable, Sendable {
    struct App: Equatable, Sendable {
        let id: String
        let name: String
        let url: URL?

        // Browser and conferencing helpers often live inside the main application bundle.
        static func enclosingApp(_ url: URL) -> URL? {
            var path = url
            var app: URL?
            while path.pathComponents.count > 1 {
                if path.pathExtension == "app" { app = path }
                path.deleteLastPathComponent()
            }
            return app
        }

        // An audio helper without a Launch Services entry can still have a host .app.
        private static func executable(_ pid: pid_t) -> URL? {
            let size = 4 * Int(MAXPATHLEN) // PROC_PIDPATHINFO_MAXSIZE in sys/proc_info.h
            var path = [CChar](repeating: 0, count: size)
            guard proc_pidpath(pid, &path, UInt32(size)) > 0 else { return nil }
            return URL(fileURLWithFileSystemRepresentation: path, isDirectory: false, relativeTo: nil)
        }

        static func resolve(_ client: MicrophoneUsage.Client) -> Self {
            let running = client.pid.flatMap { NSRunningApplication(processIdentifier: $0) }
            let bundleID = running?.bundleIdentifier ?? client.bundleID
            let path = running?.executableURL ?? client.pid.flatMap(executable)
            let url = (running?.bundleURL ?? path).flatMap(enclosingApp)
                ?? bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.flatMap(enclosingApp)
            let bundle = url.flatMap(Bundle.init(url:))
            let id = bundle?.bundleIdentifier ?? url?.path ?? bundleID
                ?? client.pid.map { "pid:\($0)" } ?? "process:\(client.object)"
            let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url?.deletingPathExtension().lastPathComponent ?? running?.localizedName
                ?? path?.lastPathComponent ?? bundleID ?? "Unidentified app"
            return App(id: id, name: name, url: url)
        }
    }

    struct Group: Equatable, Sendable {
        let name: String
        let apps: [App]
    }

    let apps: [App]
    let groups: [Group]
    let incomplete: Bool

    init(_ usage: MicrophoneUsage, resolve: (MicrophoneUsage.Client) -> App = App.resolve) {
        var unique = [String: App]()
        var members = [UInt32: Set<String>]()
        for client in usage.clients {
            let app = resolve(client)
            unique[app.id] = app
            // Preserve a known client even if its input vanished during the scan.
            for input in client.inputs.isEmpty ? [0] : client.inputs {
                members[input, default: []].insert(app.id)
            }
        }
        let sorted = unique.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        apps = sorted
        groups = members.sorted { $0.key < $1.key }.map { input, ids in
            Group(name: usage.names[input] ?? "Unknown input", apps: sorted.filter { ids.contains($0.id) })
        }
        incomplete = usage.incomplete
    }
}

@MainActor
final class MicrophoneAppsMenu {
    private static let title = "In Use By"
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    private let submenu = NSMenu(title: title)
    private let queue = DispatchQueue(label: "HoldMic.microphoneApps", qos: .userInitiated)
    private var monitor: (id: UUID, timer: DispatchSourceTimer)?
    private var displayed: MicrophoneApps?

    init() {
        item.setMenuSymbol("square.grid.2x2")
        submenu.autoenablesItems = false
        item.submenu = submenu
        reset()
    }

    // NSMenuDelegate allows changing items in menuNeedsUpdate, not in menuWillOpen.
    func reset() {
        displayed = nil
        setTitle(icons: [])
        item.badge = nil
        item.setAccessibilityLabel(Self.title)
        submenu.items = [info("Checking…")]
    }

    // Poll only during tracking, independently of the queue that handles mute commands.
    func start(read: @escaping @Sendable () -> MicrophoneUsage = { .current() }) {
        guard monitor == nil else { return }
        let id = UUID()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            let apps = MicrophoneApps(read())
            DispatchQueue.main.async { [weak self] in
                guard let self, self.monitor?.id == id else { return }
                self.show(apps)
            }
        }
        monitor = (id, timer)
        timer.resume()
    }

    func stop() {
        monitor?.timer.cancel()
        monitor = nil
    }

    func show(_ usage: MicrophoneApps) {
        guard displayed != usage else { return }
        displayed = usage
        let count = usage.apps.count
        let summary = usage.incomplete ? (count == 0 ? "Unavailable" : "\(count)+")
            : (count == 1 ? "1 app" : "\(count) apps")
        item.badge = NSMenuItemBadge(string: summary)
        item.setAccessibilityLabel("\(Self.title), \(summary)")

        var icons = [String: NSImage]()
        for app in usage.apps {
            let icon = app.url.map { NSWorkspace.shared.icon(forFile: $0.path) }
                ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)
            icons[app.id] = icon?.copy() as? NSImage
            icons[app.id]?.size = NSSize(width: 18, height: 18)
        }
        setTitle(icons: usage.apps.prefix(3).compactMap { icons[$0.id] })

        var rows = [NSMenuItem]()
        for group in usage.groups {
            if !rows.isEmpty { rows.append(.separator()) }
            rows.append(.sectionHeader(title: group.name))
            for app in group.apps {
                let row = info(app.name)
                row.setMenuIcon(icons[app.id])
                rows.append(row)
            }
        }
        if rows.isEmpty {
            rows.append(info(usage.incomplete ? "Microphone usage unavailable" : "No apps detected"))
        } else if usage.incomplete {
            rows += [.separator(), info("Some usage details are unavailable")]
        }
        submenu.items = rows
    }

    private func info(_ title: String) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        row.isEnabled = false
        return row
    }

    // Keep the native submenu arrow, highlight, accessibility and keyboard navigation.
    private func setTitle(icons: [NSImage]) {
        guard !icons.isEmpty else {
            // Clearing attributedTitle alone leaves the attachment character in title.
            item.attributedTitle = nil
            item.title = Self.title
            return
        }
        let size = NSSize(width: 18 + 14 * CGFloat(icons.count - 1), height: 18)
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: size, flipped: false) { _ in
            for (index, icon) in icons.enumerated() {
                icon.draw(at: NSPoint(x: 14 * index, y: 0), from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        attachment.bounds = NSRect(origin: NSPoint(x: 0, y: -4), size: size)
        // Leave space for the symbol, a two-digit badge and the submenu arrow at 310 pt.
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 160)]
        let title = NSMutableAttributedString(string: Self.title + "\t", attributes: [.font: NSFont.menuFont(ofSize: 0)])
        title.append(NSAttributedString(attachment: attachment))
        title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
        item.attributedTitle = title
    }
}
