import Foundation

public enum HUDStyle: String, CaseIterable {
    case flat, frostedGlass, liquidGlass, compactGlass

    public static let defaultStyle: Self = Self.liquidGlass.isAvailable ? .liquidGlass : .frostedGlass

    public var isAvailable: Bool {
        switch self {
        case .flat, .frostedGlass:
            return true
        case .liquidGlass, .compactGlass:
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) { return true }
            #endif
            return false
        }
    }

    public var title: String {
        switch self {
        case .flat: return "Flat"
        case .frostedGlass: return "Frosted Glass"
        case .liquidGlass: return "Liquid Glass"
        case .compactGlass: return "Compact Glass"
        }
    }

    public var size: CGSize {
        self == .compactGlass ? CGSize(width: 80, height: 40) : CGSize(width: 150, height: 48)
    }

    public func size(at scale: CGFloat, menuBar: Bool = false) -> CGSize {
        let base: CGSize
        if menuBar {
            base = self == .compactGlass ? CGSize(width: 76, height: 72) : HUDLayout.menuBarSize
        } else {
            base = size
        }
        return CGSize(width: (base.width * scale).rounded(), height: (base.height * scale).rounded())
    }

    public static func load(from defaults: UserDefaults, menuBar: Bool = false) -> Self {
        // Keep a saved glass preference intact for a future macOS upgrade.
        guard let value = defaults.string(forKey: menuBar ? "menuBarHUDStyle" : "hudStyle"),
              let style = Self(rawValue: value), style.isAvailable else { return defaultStyle }
        return style
    }

    public func save(to defaults: UserDefaults, menuBar: Bool = false) {
        defaults.set(rawValue, forKey: menuBar ? "menuBarHUDStyle" : "hudStyle")
    }
}
