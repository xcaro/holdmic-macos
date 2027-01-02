import AppKit
import HoldMicAudio
import UniformTypeIdentifiers

struct MicrophoneApps: Equatable, Sendable {
    struct App: Equatable, Sendable {
        let id: String
        let name: String
        let url: URL?
        var iconSource: NSRunningApplication?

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

        static func runningApps() -> [pid_t: App] {
            var apps = [pid_t: App]()
            for app in NSWorkspace.shared.runningApplications {
                guard app.processIdentifier > 1, let url = app.bundleURL, url.pathExtension == "app",
                      enclosingApp(url) == url, let name = app.localizedName, !name.isEmpty else { continue }
                apps[app.processIdentifier] = App(id: app.bundleIdentifier ?? url.path, name: name, url: url)
            }
            return apps
        }

        private static func parentPID(_ pid: pid_t) -> pid_t? {
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
            return pid_t(exactly: info.pbsi_ppid)
        }

        private static func unique(_ matches: [App]) -> App? {
            guard let host = matches.first, matches.allSatisfy({ $0.id == host.id }) else { return nil }
            return host
        }

        private static func isService(_ location: URL?) -> Bool {
            // Without a workspace entry we have only the executable inside the bundle.
            location?.pathComponents.contains { $0.hasSuffix(".appex") || $0.hasSuffix(".xpc") } == true
        }

        // A detached audio service may be launched directly by launchd. Consult
        // the process tree only for helpers, never for an independent executable.
        static func host(pid: pid_t?, bundleID: String?, name: String?, location: URL?,
                         apps: [pid_t: App], parent: (pid_t) -> pid_t? = parentPID) -> App? {
            if let pid, let direct = apps[pid] { return direct }
            if let bundleID {
                if let exact = apps.values.first(where: { $0.id == bundleID }) { return exact }
                let helpers = apps.values.filter {
                    bundleID == $0.id + ".helper" || bundleID.hasPrefix($0.id + ".helper.")
                }
                if !helpers.isEmpty { return unique(helpers) }
            }
            if let bundleID, bundleID.hasPrefix("com.apple.WebKit."), let name {
                return webKitHost(bundleID: bundleID, name: name, candidates: Array(apps.values))
            }
            let service = isService(location)
            if service, let name {
                // The localized title of a hosted service can be "Extension (Host)".
                let matches = apps.values.filter { name.hasSuffix(" (\($0.name))") || name.hasSuffix("（\($0.name)）") }
                if !matches.isEmpty { return unique(matches) }
            }
            guard service || location == nil || location?.lastPathComponent.contains(" Helper") == true,
                  var current = pid, current > 1 else { return nil }
            var seen: Set<pid_t> = [current]
            for _ in 0..<5 {
                guard let next = parent(current), next > 1, seen.insert(next).inserted else { break }
                if let app = apps[next] { return app }
                current = next
            }
            return nil
        }

        // WebKit services live outside the host .app and share identifiers across apps.
        // Only attribute a helper if its full localized name identifies one running host.
        static func webKitHost(bundleID: String, name: String, candidates: [App],
                               localize: (String) -> String = webKitString) -> App? {
            let keys: [String]
            switch bundleID {
            case "com.apple.WebKit.GPU": keys = ["%@ Graphics and Media"]
            case "com.apple.WebKit.Networking": keys = ["%@ Networking"]
            case let id where id == "com.apple.WebKit.WebContent" || id.hasPrefix("com.apple.WebKit.WebContent."):
                keys = ["%@ Web Content", "%@ Web Content (Cached)", "%@ Web Content (Prewarmed)"]
            default: return nil
            }
            let formats = Set(keys + keys.map(localize))
            let matches = candidates.filter { app in
                formats.contains { String.localizedStringWithFormat($0, app.name) == name }
            }
            return unique(matches)
        }

        private static let webCore = Bundle(path: "/System/Library/Frameworks/WebKit.framework/Frameworks/WebCore.framework")

        private static func webKitString(_ key: String) -> String {
            webCore?.localizedString(forKey: key, value: nil, table: nil) ?? key
        }

        static func resolve(_ client: MicrophoneUsage.Client, hosts: @autoclosure () -> [pid_t: App]) -> Self {
            let running = client.pid.flatMap { NSRunningApplication(processIdentifier: $0) }
            let bundleID = running?.bundleIdentifier ?? client.bundleID
            let path = running?.executableURL ?? client.pid.flatMap(executable)
            let location = running?.bundleURL ?? path
            let enclosing = location.flatMap(enclosingApp)
            let processID = client.pid.map { "pid:\($0)" } ?? "process:\(client.object)"
            if enclosing == nil {
                if let owner = host(pid: client.pid, bundleID: bundleID, name: running?.localizedName,
                                    location: location, apps: hosts()) { return owner }
                // An extension or XPC service can run on behalf of several hosts.
                if isService(location) || bundleID?.hasPrefix("com.apple.WebKit.") == true {
                    return App(id: processID, name: running?.localizedName ?? path?.lastPathComponent
                               ?? bundleID ?? "Unidentified app", url: nil, iconSource: running)
                }
            }
            let url = enclosing
                ?? bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.flatMap(enclosingApp)
            let bundle = url.flatMap(Bundle.init(url:))
            let id = bundle?.bundleIdentifier ?? url?.path ?? bundleID ?? processID
            let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url?.deletingPathExtension().lastPathComponent ?? running?.localizedName
                ?? path?.lastPathComponent ?? bundleID ?? "Unidentified app"
            return App(id: id, name: name, url: url, iconSource: url == nil ? running : nil)
        }
    }

    struct Group: Equatable, Sendable {
        let name: String
        let apps: [App]
    }

    let apps: [App]
    let groups: [Group]
    let incomplete: Bool

    init(_ usage: MicrophoneUsage) {
        lazy var hosts = App.runningApps()
        self.init(usage) { App.resolve($0, hosts: hosts) }
    }

    init(_ usage: MicrophoneUsage, resolve: (MicrophoneUsage.Client) -> App) {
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
    private let summaryRow = MicrophoneAppsRow()
    private let submenu = NSMenu(title: title)
    private let queue = DispatchQueue(label: "HoldMic.microphoneApps", qos: .userInitiated)
    private var monitor: (id: UUID, timer: DispatchSourceTimer)?
    private var displayed: MicrophoneApps?

    init() {
        item.setMenuSymbol("square.grid.2x2")
        item.view = summaryRow
        submenu.autoenablesItems = false
        item.submenu = submenu
        reset()
    }

    // NSMenuDelegate allows changing items in menuNeedsUpdate, not in menuWillOpen.
    func reset() {
        displayed = nil
        item.badge = nil
        item.setAccessibilityLabel(Self.title)
        summaryRow.update(item, icons: [])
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
                ?? app.iconSource?.icon
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
            icons[app.id] = icon.copy() as? NSImage
            icons[app.id]?.size = NSSize(width: 18, height: 18)
        }
        summaryRow.update(item, icons: usage.apps.compactMap { icons[$0.id] })

        var rows = [NSMenuItem]()
        for group in usage.groups {
            if !rows.isEmpty { rows.append(.separator()) }
            rows.append(info(group.name, isHeader: true))
            for app in group.apps {
                rows.append(info(app.name, icon: icons[app.id]))
            }
        }
        if rows.isEmpty {
            rows.append(info(usage.incomplete ? "Microphone usage unavailable" : "No apps detected"))
        } else if usage.incomplete {
            rows += [.separator(), info("Some usage details are unavailable")]
        }
        submenu.items = rows
    }

    private func info(_ title: String, icon: NSImage? = nil, isHeader: Bool = false) -> NSMenuItem {
        let row = isHeader ? NSMenuItem.sectionHeader(title: title)
                           : NSMenuItem(title: title, action: nil, keyEquivalent: "")
        row.image = icon
        row.isEnabled = false

        // AppKit dims both section headers and disabled commands. Keep their semantics
        // and use the same full-contrast labels throughout this read-only submenu.
        let content = NSStackView()
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = [.width]
        content.spacing = 7
        content.edgeInsets = NSEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
        content.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
        if let icon {
            let image = NSImageView(image: icon)
            image.widthAnchor.constraint(equalToConstant: 18).isActive = true
            image.heightAnchor.constraint(equalToConstant: 18).isActive = true
            image.setAccessibilityElement(false)
            content.addArrangedSubview(image)
        }
        let label = NSTextField(labelWithString: title)
        label.font = isHeader ? .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
                              : .menuFont(ofSize: 0)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        let maxWidth: CGFloat = 320
        label.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true
        content.addArrangedSubview(label)
        content.setFrameSize(content.fittingSize)
        row.view = content
        row.setAccessibilityLabel(title)
        if label.intrinsicContentSize.width > maxWidth { row.toolTip = title }
        return row
    }
}

// AppKit tracks the submenu and resizes this view. Lay out the icons, count and
// disclosure together so only the space after the title stretches.
private final class MicrophoneAppsRow: NSView {
    private let symbol = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let arrow = NSImageView()
    private let icons = (0..<3).map { _ in NSImageView() }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        autoresizingMask = [.width]
        title.font = .menuFont(ofSize: 0)
        count.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        count.alignment = .center
        arrow.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        arrow.imageScaling = .scaleNone
        for view in [symbol, title, count, arrow] + icons {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    func update(_ item: NSMenuItem, icons images: [NSImage]) {
        symbol.image = item.image
        title.stringValue = item.title
        count.stringValue = item.badge?.stringValue ?? ""
        count.isHidden = item.badge == nil
        for (index, icon) in icons.enumerated() {
            icon.image = index < images.count ? images[index] : nil
            icon.isHidden = icon.image == nil
        }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        // Match the leading columns used by the other menu items.
        let checked = enclosingMenuItem?.menu?.items.contains { !$0.isHidden && $0.state != .off } == true
        let leading: CGFloat = checked ? 28 : 14
        symbol.frame = NSRect(x: leading, y: 3, width: 18, height: 18)
        title.sizeToFit()
        title.setFrameOrigin(NSPoint(x: symbol.frame.maxX + 2, y: floor(bounds.midY - title.frame.height / 2)))
        arrow.frame = NSRect(x: bounds.maxX - 28, y: 5, width: 10, height: 14)
        let size = count.intrinsicContentSize
        let width = ceil(size.width) + 12
        count.frame = NSRect(x: arrow.frame.minX - 10 - width, y: floor(bounds.midY - size.height / 2),
                             width: width, height: size.height)
        var end = count.frame.minX - 6
        for icon in icons.reversed() where !icon.isHidden {
            icon.frame = NSRect(x: end - 18, y: 3, width: 18, height: 18)
            end -= 14
        }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        let color: NSColor = enclosingMenuItem?.isHighlighted == true ? .selectedMenuItemTextColor : .labelColor
        guard symbol.contentTintColor != color else { return }
        title.textColor = color
        count.textColor = color
        symbol.contentTintColor = color
        arrow.contentTintColor = color
    }

    override func draw(_ dirtyRect: NSRect) {
        if enclosingMenuItem?.isHighlighted == true {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 7, yRadius: 7).fill()
        } else if !count.isHidden {
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: count.frame.insetBy(dx: 0, dy: -1), xRadius: 8, yRadius: 8).fill()
        }
    }
}
