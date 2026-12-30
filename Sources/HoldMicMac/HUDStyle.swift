import Foundation

public enum HUDStyle: String, CaseIterable {
    case flat, frostedGlass, liquidGlass, compactGlass

    public static let defaultStyle = Self.liquidGlass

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

    public static func load(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: "hudStyle").flatMap(Self.init(rawValue:)) ?? defaultStyle
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: "hudStyle")
    }
}
