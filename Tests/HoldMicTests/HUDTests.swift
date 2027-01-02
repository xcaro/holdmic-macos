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
                func render(_ label: some View, size: CGSize) throws -> NSBitmapImageRep {
                    let hud = label
                        .environment(\.colorScheme, scheme)
                        .environment(\.layoutDirection, .leftToRight)
                        .background(Color.gray)
                    // Without AppKit hosting, ImageRenderer can skip the entire glass subtree.
                    let host = NSHostingView(rootView: hud)
                    XCTAssertEqual(host.fittingSize, size)
                    return NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage))
                }
                // Sample the middle waveform bar and the gap just to its left in both layouts.
                func brightness(_ bitmap: NSBitmapImageRep, fromRight offset: Int) throws -> CGFloat {
                    let color = bitmap.colorAt(x: bitmap.pixelsWide - offset, y: bitmap.pixelsHigh / 2)
                    return try XCTUnwrap(color?.usingColorSpace(.genericGray)).whiteComponent
                }
                let bitmap = try render(HUDLabel(state: .live, style: style, preview: true), size: style.size)
                let bar = try brightness(bitmap, fromRight: 23)
                let background = try brightness(bitmap, fromRight: 34)
                XCTAssertGreaterThan(scheme == .light ? background - bar : bar - background, 0.2,
                                     "\(style.title) in \(scheme) mode")
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    // Both placements should match the system material, whatever tint the user chose.
                    let reference = try render(Color.clear.frame(width: style.size.width, height: style.size.height)
                        .glassEffect(in: Capsule(style: .circular)), size: style.size)
                    let expected = try brightness(reference, fromRight: 34)
                    XCTAssertEqual(background, expected, accuracy: 0.02)
                    let menuSize = style.size(at: 1, menuBar: true)
                    let menu = try render(MenuBarHUD(state: .live, style: style, preview: true), size: menuSize)
                    let menuReference = try render(Color.clear.frame(width: menuSize.width, height: menuSize.height)
                        .glassEffect(in: .rect(cornerRadius: 21)), size: menuSize)
                    let margin = Int(menuSize.width / 6)
                    XCTAssertEqual(try brightness(menu, fromRight: margin),
                                   try brightness(menuReference, fromRight: margin), accuracy: 0.02,
                                   "\(style.title) menu bar in \(scheme) mode")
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
        defaults.set("unknown", forKey: "sharedHUDStyle")
        XCTAssertEqual(HUDStyle.load(from: defaults), HUDStyle.defaultStyle)
        defaults.set(false, forKey: "showHUD")
        defaults.set("underline", forKey: "menuBarStyle")
        XCTAssertEqual(HUDStyle.allCases.map(\.title), ["Flat", "Frosted Glass", "Liquid Glass", "Compact Glass"])
        for style in HUDStyle.allCases {
            style.save(to: defaults)
            XCTAssertEqual(HUDStyle.load(from: defaults), style.isAvailable ? style : .frostedGlass)
            XCTAssertEqual(defaults.string(forKey: "sharedHUDStyle"), style.rawValue)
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

    func testMigratesActiveHUDStyleOnceBeforeChangingPosition() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for followsMenu in [true, false] {
            defaults.removePersistentDomain(forName: suite)
            var layout = HUDLayout(vertical: .bottom, horizontal: .center)
            layout.followsMenuBarIcon = followsMenu
            layout.save(to: defaults)
            defaults.set("flat", forKey: "hudStyle")
            defaults.set("compactGlass", forKey: "menuBarHUDStyle")
            let selected: HUDStyle = followsMenu ? .compactGlass : .flat
            let resolved = selected.isAvailable ? selected : .defaultStyle
            XCTAssertEqual(HUDStyle.load(from: defaults), resolved)
            XCTAssertEqual(defaults.string(forKey: "sharedHUDStyle"), selected.rawValue)
            layout.followsMenuBarIcon.toggle()
            layout.save(to: defaults)
            XCTAssertEqual(HUDStyle.load(from: defaults), resolved)
        }
    }

    func testMigrationKeepsDefaultWhenOnlyInactivePositionHadACustomStyle() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "hudFollowsMenuBarIcon")
        defaults.set("flat", forKey: "hudStyle")
        XCTAssertEqual(HUDStyle.load(from: defaults), .defaultStyle)
        defaults.set(false, forKey: "hudFollowsMenuBarIcon")
        XCTAssertEqual(HUDStyle.load(from: defaults), .defaultStyle)
    }

    func testStyleAndSizeSurvivePositionChangesAndRelaunch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for style in HUDStyle.allCases {
            style.save(to: defaults)
            var layout = HUDLayout()
            for followsMenu in [true, false, true] {
                layout.followsMenuBarIcon = followsMenu
                layout.save(to: defaults)
                XCTAssertEqual(HUDStyle.load(from: defaults), style.isAvailable ? style : .defaultStyle)
                XCTAssertEqual(defaults.string(forKey: "sharedHUDStyle"), style.rawValue)
            }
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
                let preview = SettingsPreview(icon: MenuBarIcon(), hudStyle: style, layout: layout)
                XCTAssertLessThanOrEqual(position.frame.height + HUDLayout.menuBarGap + SettingsPreview.barHeight,
                                         preview.previewHeight)
                let grid = HUDLabel(state: .live, style: style, preview: true, scale: scale)
                XCTAssertEqual(NSHostingView(rootView: grid).fittingSize, style.size(at: scale))
                XCTAssertEqual(style.size(at: scale).width, (style.size.width * scale).rounded())
            }
        }
        XCTAssertLessThan(HUDStyle.compactGlass.size(at: 1, menuBar: true).width,
                          HUDStyle.liquidGlass.size(at: 1, menuBar: true).width)
    }

    @MainActor
    func testDisplayGlassHUDsHaveSemicircularEnds() throws {
        try XCTSkipUnless(HUDStyle.liquidGlass.isAvailable, "Native glass requires macOS 26 and Xcode 26.")
        for style in [HUDStyle.liquidGlass, .compactGlass] {
            for scale in [HUDLayout.scaleRange.lowerBound, 1, HUDLayout.scaleRange.upperBound] {
                let hud = HUDLabel(state: .live, style: style, preview: true, scale: scale)
                let host = NSHostingView(rootView: hud)
                let renderer = ImageRenderer(content: host.rootView)
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                let inset = bitmap.pixelsHigh / 10
                for x in [inset, bitmap.pixelsWide - 1 - inset] {
                    // A semicircle clears the corners but covers the middle at the same x.
                    for y in [inset, bitmap.pixelsHigh - 1 - inset] {
                        XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent, 0.3)
                    }
                    let middle = try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2))
                    XCTAssertGreaterThan(middle.alphaComponent, 0.5)
                }
            }
        }
    }

    @MainActor
    func testGlassMenuBarPointerStaysConnectedAtScreenEdges() throws {
        try XCTSkipUnless(HUDStyle.liquidGlass.isAvailable, "Native glass requires macOS 26 and Xcode 26.")
        for style in [HUDStyle.liquidGlass, .compactGlass] {
            for scale in [HUDLayout.scaleRange.lowerBound, HUDLayout.scaleRange.upperBound] {
                let size = style.size(at: scale, menuBar: true)
                let ratio = size.width / HUDLayout.menuBarSize.width
                for x in [16 * ratio, size.width - 16 * ratio] {
                    let hud = MenuBarHUD(state: .live, pointerX: x, style: style, scale: scale, preview: true)
                    let host = NSHostingView(rootView: hud)
                    let renderer = ImageRenderer(content: host.rootView)
                    renderer.scale = 2
                    let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                    func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
                        try XCTUnwrap(bitmap.colorAt(x: Int(x * renderer.scale), y: Int(y * renderer.scale))).alphaComponent
                    }
                    for y in stride(from: 1.0, through: 12.0, by: 1.0) {
                        XCTAssertGreaterThan(try alpha(x, y * ratio), 0.5)
                    }
                    XCTAssertLessThan(try alpha(size.width / 2, 4 * ratio), 0.3)
                }
            }
        }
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
    func testUnmutedStatusAndVisibilityLabels() {
        XCTAssertEqual(Indicator.live.statusImage.accessibilityDescription, "Unmuted")
        XCTAssertEqual(HUDLabel(state: .live, style: .flat).statusTitle, "Unmuted")
        XCTAssertEqual(HUDLabel(state: .standby, style: .flat, feedback: .muted).statusTitle, "Muted")
        XCTAssertEqual(HUDVisibility.whileLive.rawValue, "While unmuted")
    }

    @MainActor
    func testUnmutedMicRetainsTheErrorWarningForAnotherInput() throws {
        let hud = HUDLabel(state: .live, style: .flat, icon: MenuBarIcon(style: .badge),
                           feedback: .error, preview: true)
        XCTAssertEqual(hud.statusTitle, "Unmuted · Error")
        let host = NSHostingView(rootView: hud)
        XCTAssertEqual(host.fittingSize, CGSize(width: 210, height: 48))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(ImageRenderer(content: host.rootView).cgImage))
        XCTAssertFalse(redPixels(in: bitmap).isEmpty)
    }

    @MainActor
    func testCombinedWarningFitsAtEveryHUDScaleAndLeavesCompactGlassUnchanged() {
        for style in HUDStyle.allCases {
            let range = HUDLayout.scaleRange
            for scale in stride(from: range.lowerBound, through: range.upperBound, by: 0.05) {
                let hud = HUDLabel(state: .live, style: style, feedback: .error, preview: true, scale: scale)
                let size = NSHostingView(rootView: hud).fittingSize
                XCTAssertEqual(size, hud.size)
                let regular = style.size(at: scale)
                if style == .compactGlass {
                    XCTAssertEqual(size, regular)
                } else {
                    let text = Text(hud.statusTitle).font(.system(size: 15 * scale, weight: .medium))
                    let width = NSHostingView(rootView: text).fittingSize.width
                    // Include the icon, waveform, spacing and capsule padding.
                    let margins: CGFloat = style == .liquidGlass ? 88 : 81
                    XCTAssertGreaterThanOrEqual(size.width - margins * scale, width, "\(style) at \(scale)")
                    XCTAssertEqual(size.height, regular.height)
                }
            }
        }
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
