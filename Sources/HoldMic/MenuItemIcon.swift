import AppKit

@MainActor
extension NSMenuItem {
    func setMenuSymbol(_ name: String) {
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        setMenuIcon(icon)
    }

    func setMenuIcon(_ icon: NSImage?) {
        image = icon
        if #available(macOS 27, *) {
            #if compiler(>=6.4)
            preferredImageVisibility = .visible
            #else
            // The macOS 27 runtime can hide images by default even for apps built
            // with older SDKs. Use the same public property via KVC on those builds.
            let visible = 1 // NSMenuItemImageVisibilityVisible
            setValue(visible, forKey: "preferredImageVisibility")
            #endif
        }
    }
}
