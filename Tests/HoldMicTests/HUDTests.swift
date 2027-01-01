import SwiftUI
import XCTest
import HoldMicCore
import HoldMicMac
@testable import HoldMic

final class HUDTests: XCTestCase {
    func testGlassAvailabilityAndDefaultStyle() {
        #if compiler(>=6.2)
        let nativeGlass = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
        #else
        let nativeGlass = false
        #endif
        XCTAssertEqual(HUDStyle.allCases.filter(\.isAvailable),
                       nativeGlass ? HUDStyle.allCases : [.flat, .frostedGlass])
        XCTAssertEqual(HUDStyle.defaultStyle, nativeGlass ? .liquidGlass : .frostedGlass)
    }

    @MainActor
    func testGlassHUDsReverseContrastWithAppearance() throws {
        try XCTSkipUnless(HUDStyle.liquidGlass.isAvailable, "Native glass requires macOS 26 and Xcode 26.")
        for style in [HUDStyle.liquidGlass, .compactGlass] {
            for scheme in [ColorScheme.light, .dark] {
                func render(_ label: some View) throws -> NSBitmapImageRep {
                    let hud = label
                        .environment(\.colorScheme, scheme)
                        .environment(\.layoutDirection, .leftToRight)
                        .background(Color.gray)
                    // Without AppKit hosting, ImageRenderer can skip the entire glass subtree.
                    let host = NSHostingView(rootView: hud)
                    XCTAssertEqual(host.fittingSize, style.size)
                    return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage))
                }
                // Sample the middle waveform bar and the gap just to its left in both layouts.
                func brightness(_ bitmap: NSBitmapImageRep, fromRight offset: Int) throws -> CGFloat {
                    let color = bitmap.colorAt(x: bitmap.pixelsWide - offset, y: bitmap.pixelsHigh / 2)
                    return try XCTUnwrap(color?.usingColorSpace(.genericGray)).whiteComponent
                }
                let bitmap = try render(HUDLabel(state: .live, style: style, preview: true))
                let bar = try brightness(bitmap, fromRight: 23)
                let background = try brightness(bitmap, fromRight: 34)
                XCTAssertGreaterThan(scheme == .light ? background - bar : bar - background, 0.2,
                                     "\(style.title) in \(scheme) mode")
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    // Compare with the current system appearance instead of assuming a fixed tint.
                    let reference = try render(Color.clear.frame(width: style.size.width, height: style.size.height)
                        .glassEffect(.clear, in: .capsule))
                    XCTAssertEqual(background, try brightness(reference, fromRight: 34), accuracy: 0.02)
                }
                #endif
            }
        }
    }

    func testSavedStyleSurvivesFallbackAndIsIndependentOfVisibilityAndMenuIcon() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HUDStyle.load(from: defaults), HUDStyle.defaultStyle)
        defaults.set("unknown", forKey: "hudStyle")
        XCTAssertEqual(HUDStyle.load(from: defaults), HUDStyle.defaultStyle)
        defaults.set(false, forKey: "showHUD")
        defaults.set("underline", forKey: "menuBarStyle")
        XCTAssertEqual(HUDStyle.allCases.map(\.title), ["Flat", "Frosted Glass", "Liquid Glass", "Compact Glass"])
        for style in HUDStyle.allCases {
            style.save(to: defaults)
            XCTAssertEqual(HUDStyle.load(from: defaults), style.isAvailable ? style : .frostedGlass)
            XCTAssertEqual(defaults.string(forKey: "hudStyle"), style.rawValue)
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

    func testMenuBarPositionPersistsWithGridFallback() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(HUDLayout.load(from: defaults).followsMenuBarIcon)

        var layout = HUDLayout(vertical: .bottom, horizontal: .right)
        layout.scale = 1.25
        layout.followsMenuBarIcon = true
        layout.save(to: defaults)
        XCTAssertEqual(HUDLayout.load(from: defaults), layout)

        layout.followsMenuBarIcon = false
        layout.save(to: defaults)
        XCTAssertEqual(HUDLayout.load(from: defaults), layout)
    }

    func testIndependentStylesAndSharedSizeSurviveRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        HUDStyle.flat.save(to: defaults)
        for style in HUDStyle.allCases {
            style.save(to: defaults, menuBar: true)
            XCTAssertEqual(HUDStyle.load(from: defaults), .flat)
            XCTAssertEqual(HUDStyle.load(from: defaults, menuBar: true), style.isAvailable ? style : .defaultStyle)
            XCTAssertEqual(defaults.string(forKey: "menuBarHUDStyle"), style.rawValue)
        }
        for saved in [0.0, -1, 1.6] {
            defaults.set(saved, forKey: "hudScale")
            XCTAssertEqual(HUDLayout.load(from: defaults).scale, 1)
        }
        for scale in [HUDLayout.scaleRange.lowerBound, 1, HUDLayout.scaleRange.upperBound] {
            var layout = HUDLayout()
            layout.scale = scale
            layout.save(to: defaults)
            XCTAssertEqual(HUDLayout.load(from: defaults).scale, scale)
        }
    }

    @MainActor
    func testAllHUDStylesFitTheScaledPanelAndPointAtTheMenuBar() throws {
        let screen = CGRect(x: -1440, y: -900, width: 1440, height: 900)
        let visible = CGRect(x: -1440, y: -840, width: 1440, height: 816)
        let icon = CGRect(x: -202, y: -24, width: 24, height: 24)
        var layout = HUDLayout()
        layout.followsMenuBarIcon = true
        for style in HUDStyle.allCases {
            for scale in [HUDLayout.scaleRange.lowerBound, 1, HUDLayout.scaleRange.upperBound] {
                layout.scale = scale
                let position = try XCTUnwrap(layout.menuBarPlacement(icon: icon, screen: screen,
                    visible: visible, safeTop: 32, style: style))
                let bubble = MenuBarHUD(state: .live, pointerX: position.pointerX, style: style, scale: scale, preview: true)
                XCTAssertEqual(NSHostingView(rootView: bubble).fittingSize, position.frame.size)
                XCTAssertEqual(position.frame.minX + position.pointerX, icon.midX)
                XCTAssertEqual(position.frame.maxY, -32 - HUDLayout.menuBarGap)
                XCTAssertTrue(visible.contains(position.frame))
                XCTAssertLessThanOrEqual(position.frame.height + HUDLayout.menuBarGap + 28, MenuBarPreview.hudPreviewHeight)
                let grid = HUDLabel(state: .live, style: style, preview: true, scale: scale)
                XCTAssertEqual(NSHostingView(rootView: grid).fittingSize, style.size(at: scale))
                XCTAssertEqual(style.size(at: scale).width, (style.size.width * scale).rounded())
            }
        }
        XCTAssertLessThan(HUDStyle.compactGlass.size(at: 1, menuBar: true).width,
                          HUDStyle.liquidGlass.size(at: 1, menuBar: true).width)
    }

    @MainActor
    func testMenuBarHUDKeepsPointerAndDistinguishesLiveFromMuted() throws {
        for scheme in [ColorScheme.light, .dark] {
            for state in [Indicator.live, .muted] {
                // Use the preview material because ImageRenderer substitutes a
                // placeholder for the behind-window NSVisualEffectView.
                let hud = MenuBarHUD(state: state, pointerX: 36, icon: MenuBarIcon(style: .badge), preview: true)
                    .environment(\.colorScheme, scheme)
                let host = NSHostingView(rootView: hud)
                XCTAssertEqual(host.fittingSize, HUDLayout.menuBarSize)
                let image = try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage)
                let bitmap = NSBitmapImageRep(cgImage: image)
                func pixel(_ x: Int, _ y: Int) throws -> NSColor {
                    try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                }
                XCTAssertGreaterThan(try pixel(36, 4).alphaComponent, 0.8)
                XCTAssertLessThan(try pixel(56, 4).alphaComponent, 0.5)
                let redBounds = redPixels(in: bitmap)
                XCTAssertEqual(!redBounds.isEmpty, state == .live)
                if state == .live {
                    XCTAssertGreaterThan(redBounds.minX, CGFloat(bitmap.pixelsWide) / 2)
                }
            }
        }
    }

    @MainActor
    func testHUDsRenderTheSelectedIconStyle() throws {
        func render(_ hud: some View) throws -> NSBitmapImageRep {
            let host = NSHostingView(rootView: hud.environment(\.colorScheme, .dark))
            return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage))
        }

        let underline = MenuBarIcon(style: .underline)
        let badge = MenuBarIcon(style: .badge)
        let underlineHUD = try render(MenuBarHUD(state: .live, icon: underline, preview: true))
        let badgeHUD = try render(MenuBarHUD(state: .live, icon: badge, preview: true))
        let dash = redPixels(in: underlineHUD)
        let disc = redPixels(in: badgeHUD)
        XCTAssertFalse(dash.isEmpty)
        XCTAssertGreaterThan(dash.width, 2 * dash.height)
        XCTAssertGreaterThan(disc.height, dash.height)
        XCTAssertEqual(dash.midX, CGFloat(underlineHUD.pixelsWide) / 2, accuracy: 2)

        let gridDash = try render(HUDLabel(state: .live, style: .flat, icon: underline, preview: true))
        let gridDisc = try render(HUDLabel(state: .live, style: .flat, icon: badge, preview: true))
        XCTAssertNotEqual(gridDash.tiffRepresentation, gridDisc.tiffRepresentation)
    }

    @MainActor
    func testClassicHUDIconSitsDirectlyOnTheCapsule() throws {
        for style in [HUDStyle.flat, .frostedGlass] {
            let hud = HUDLabel(state: .idle, style: style, preview: true)
                .background(Color.indigo)
            let renderer = ImageRenderer(content: hud)
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            // Compare the margin inside the icon frame with the gap before the title.
            func background(at x: Int) throws -> CGFloat {
                let color = bitmap.colorAt(x: x * 2, y: bitmap.pixelsHigh / 2)
                return try XCTUnwrap(color?.usingColorSpace(.genericGray)).whiteComponent
            }
            XCTAssertEqual(try background(at: 10), try background(at: 44), accuracy: 0.01, style.title)
        }
    }

    @MainActor
    func testLiveMicRetainsTheErrorWarningForAnotherInput() throws {
        let hud = HUDLabel(state: .live, style: .flat, icon: MenuBarIcon(style: .badge),
                           feedback: .error, preview: true)
        XCTAssertEqual(hud.statusTitle, "Live · Error")
        let host = NSHostingView(rootView: hud)
        XCTAssertEqual(host.fittingSize, HUDStyle.flat.size)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage))
        XCTAssertFalse(redPixels(in: bitmap).isEmpty)
    }

    @MainActor
    func testBothHUDLayoutsFollowTheMenuBarBlinkFrame() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let frame = MenuBarFrame()
        let icon = MenuBarIcon(style: .underline, symbol: .waveform, motion: .blink, frame: frame)
        func showsRed(_ view: some View) throws -> Bool {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            return !redPixels(in: bitmap).isEmpty
        }
        for (phase, bright) in [(0.0, true), (MenuBarMotion.blinkOnFraction, false)] {
            frame.phase = phase
            XCTAssertEqual(try showsRed(MenuBarIconView(state: .live, icon: icon)), bright)
            XCTAssertEqual(try showsRed(MenuBarHUD(state: .live, icon: icon, preview: true)), bright)
            XCTAssertEqual(try showsRed(HUDLabel(state: .live, style: .flat, icon: icon, preview: true)), bright)
        }
    }

    private func redPixels(in bitmap: NSBitmapImageRep) -> CGRect {
        var bounds = CGRect.null
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.8, color.redComponent - color.greenComponent > 0.3 else { continue }
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return bounds
    }

    func testMenuBarPlacementCentersBelowIconAndRespectsVisibleEdges() throws {
        var layout = HUDLayout()
        layout.followsMenuBarIcon = true
        let screen = CGRect(x: -1920, y: -1080, width: 1920, height: 1080)
        let visible = CGRect(x: -1848, y: -1080, width: 1848, height: 1056)
        let icon = CGRect(x: -312, y: -24, width: 24, height: 24)

        let centered = try XCTUnwrap(layout.menuBarPlacement(icon: icon, screen: screen, visible: visible, safeTop: 32))
        XCTAssertEqual(centered.frame, CGRect(x: -356, y: -150, width: 112, height: 107))
        XCTAssertEqual(centered.pointerX, 56)

        let leftIcon = icon.offsetBy(dx: -1500, dy: 0)
        let left = try XCTUnwrap(layout.menuBarPlacement(icon: leftIcon, screen: screen, visible: visible, safeTop: 0))
        XCTAssertEqual(left.frame, CGRect(x: -1832, y: -142, width: 112, height: 107))
        XCTAssertEqual(left.frame.minX + left.pointerX, leftIcon.midX)

        let right = try XCTUnwrap(layout.menuBarPlacement(icon: icon.offsetBy(dx: 288, dy: -8),
                                                          screen: screen, visible: visible, safeTop: 0))
        XCTAssertEqual(right.frame, CGRect(x: -128, y: -150, width: 112, height: 107))
        XCTAssertEqual(right.pointerX, 96)
    }

    func testMenuBarPlacementRequiresEnabledPositionAndVisibleIcon() {
        var layout = HUDLayout()
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 958)
        let icon = CGRect(x: 1300, y: 958, width: 24, height: 24)

        XCTAssertNil(layout.menuBarPlacement(icon: icon, screen: screen, visible: visible, safeTop: 0))
        layout.followsMenuBarIcon = true
        XCTAssertNil(layout.menuBarPlacement(icon: .zero, screen: screen, visible: visible, safeTop: 0))
        XCTAssertNil(layout.menuBarPlacement(icon: icon.offsetBy(dx: 300, dy: 0),
                                             screen: screen, visible: visible, safeTop: 0))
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
