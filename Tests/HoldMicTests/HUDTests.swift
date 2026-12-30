import XCTest
import HoldMicMac

final class HUDTests: XCTestCase {
    func testFourStyleChoicesPersistIndependentlyOfVisibilityAndMenuIcon() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HUDStyle.load(from: defaults), .liquidGlass)
        defaults.set("unknown", forKey: "hudStyle")
        XCTAssertEqual(HUDStyle.load(from: defaults), .liquidGlass)
        defaults.set(false, forKey: "showHUD")
        defaults.set("underline", forKey: "menuBarStyle")
        XCTAssertEqual(HUDStyle.allCases.map(\.title), ["Flat", "Frosted Glass", "Liquid Glass", "Compact Glass"])
        for style in HUDStyle.allCases {
            style.save(to: defaults)
            XCTAssertEqual(HUDStyle.load(from: defaults), style)
            XCTAssertEqual(style.size, style == .compactGlass ? CGSize(width: 80, height: 40) : CGSize(width: 150, height: 48))
            XCTAssertEqual(defaults.object(forKey: "showHUD") as? Bool, false)
            XCTAssertEqual(defaults.string(forKey: "menuBarStyle"), "underline")
        }
    }

    func testTopCenterUsesScreenMidpointAndClearsMenuBarOrCamera() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 72, y: 0, width: 1440, height: 945)
        for size in HUDStyle.allCases.map(\.size) {
            let origin = HUDLayout().origin(for: size, screen: screen, visible: visible, safeTop: 32)
            XCTAssertEqual(origin.x + size.width / 2, screen.midX)
            XCTAssertEqual(origin.y + size.height, visible.maxY - 16)
            let hiddenMenu = HUDLayout().origin(for: size, screen: screen, visible: screen, safeTop: 32)
            XCTAssertEqual(hiddenMenu.y + size.height, screen.maxY - 32 - 16)
        }
    }

    func testTopCenterOnSecondaryDisplayWithNegativeOrigin() {
        let screen = CGRect(x: -1920, y: -1080, width: 1920, height: 1080)
        let visible = CGRect(x: -1920, y: -1010, width: 1920, height: 986)
        let origin = HUDLayout().origin(for: CGSize(width: 150, height: 48), screen: screen,
                                        visible: visible, safeTop: 0)
        XCTAssertEqual(origin, CGPoint(x: -1035, y: -88))
    }

    func testAllSixPositionsRespectScreenEdgesAndPersistIndependentlyOfStyle() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HUDLayout.load(from: defaults), HUDLayout(vertical: .top, horizontal: .center))
        let screen = CGRect(x: -1920, y: -1080, width: 1920, height: 1080)
        let visible = screen.insetBy(dx: 60, dy: 48)
        for vertical in HUDLayout.Vertical.allCases {
            for horizontal in HUDLayout.Horizontal.allCases {
                let layout = HUDLayout(vertical: vertical, horizontal: horizontal)
                layout.save(to: defaults)
                for style in HUDStyle.allCases {
                    style.save(to: defaults)
                    XCTAssertEqual(HUDLayout.load(from: defaults), layout)
                    let origin = layout.origin(for: style.size, screen: screen, visible: visible, safeTop: 32)
                    let frame = CGRect(origin: origin, size: style.size)
                    XCTAssertTrue(visible.contains(frame))
                    switch horizontal {
                    case .left: XCTAssertEqual(frame.minX, visible.minX + 16)
                    case .center: XCTAssertEqual(frame.midX, screen.midX)
                    case .right: XCTAssertEqual(frame.maxX, visible.maxX - 16)
                    }
                    if vertical == .top { XCTAssertEqual(frame.maxY, visible.maxY - 16) }
                    else { XCTAssertEqual(frame.minY, visible.minY + 16) }
                }
            }
        }
        HUDLayout(vertical: .bottom, horizontal: .right).save(to: defaults)
        defaults.set("unknown", forKey: "hudHorizontal")
        XCTAssertEqual(HUDLayout.load(from: defaults), HUDLayout(vertical: .bottom, horizontal: .center))
    }
}
