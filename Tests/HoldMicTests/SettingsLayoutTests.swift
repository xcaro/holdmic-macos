import SwiftUI
import XCTest
import HoldMicCore
import HoldMicMac
@testable import HoldMic

final class SettingsLayoutTests: XCTestCase {
    func testTabOrderAndInitialSelection() {
        XCTAssertEqual(SettingsTab.allCases.map(\.rawValue), ["General", "Microphones", "Controls", "Appearance"])
        XCTAssertEqual(SettingsSelection(microphones: Selection()).tab, .microphones)
        XCTAssertEqual(SettingsSelection(microphones: Selection(names: ["offline": "USB Mic"])).tab, .general)
    }

    func testMicrophonesBadgeCountsSelectionsIncludingDisconnectedInputs() {
        let inventory = Inventory(devices: [input(1), input(2), input(3, supportsControl: false)])
        var selection = Selection(names: ["offline": "USB Mic"])
        XCTAssertEqual(SettingsTab.microphones.badge(for: selection), 1)
        selection.includeControllableInputs(in: inventory)
        XCTAssertEqual(SettingsTab.microphones.badge(for: selection), 3)
        XCTAssertEqual(SettingsTab.allCases.filter { $0.badge(for: selection) != nil }, [.microphones])
        for uid in selection.uids {
            selection.set(uid, controlled: false, in: inventory)
        }
        XCTAssertNil(SettingsTab.microphones.badge(for: selection))
    }

    @MainActor
    func testSharedPreviewKeepsTheMenuBarAndDoesNotResizeWhileScalingTheHUD() {
        var layout = HUDLayout()
        let icon = MenuBarIcon()
        let off = SettingsPreview(icon: icon, hudStyle: nil, layout: layout)
        XCTAssertGreaterThanOrEqual(off.previewHeight, SettingsPreview.barHeight)
        for menuBar in [false, true] {
            layout.followsMenuBarIcon = menuBar
            layout.scale = HUDLayout.scaleRange.lowerBound
            let small = SettingsPreview(icon: icon, hudStyle: .flat, layout: layout)
            layout.scale = HUDLayout.scaleRange.upperBound
            let large = SettingsPreview(icon: icon, hudStyle: .flat, layout: layout)
            let padding = menuBar ? HUDLayout.menuBarGap : HUDLabel.shadowInsets.top + HUDLabel.shadowInsets.bottom
            let height = HUDStyle.flat.size(at: layout.scale, menuBar: menuBar).height
            XCTAssertGreaterThanOrEqual(large.previewHeight, SettingsPreview.barHeight + padding + height)
            XCTAssertEqual(NSHostingView(rootView: small.frame(width: 484)).fittingSize,
                           NSHostingView(rootView: large.frame(width: 484)).fittingSize)
        }
    }

    @MainActor
    func testWindowFitsTabAndContentChangesUpToScreenLimit() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: true)
        func layout(_ tab: SettingsTab, height: CGFloat, limit: CGFloat = 700) -> some View {
            SettingsLayout(tab: tab, maxHeight: limit) {
                Color.clear.frame(height: 114)
            } panel: {
                Color.clear.frame(height: height)
            }
            .modifier(SettingsWindowSizing(window: window))
        }
        let host = NSHostingController(rootView: layout(.appearance, height: 419))
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        window.center()
        func check(_ expected: CGFloat, line: UInt = #line) {
            let deadline = Date().addingTimeInterval(1)
            while host.view.frame.height != expected && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            XCTAssertEqual(host.view.frame.size, NSSize(width: 524, height: expected), line: line)
        }
        // The header stays put and the panel has 16 pt of padding above and below.
        check(565)
        let visible = window.screen?.visibleFrame
        if let visible {
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY + 1))
        }
        host.rootView = layout(.general, height: 519)
        check(665)
        if let visible { XCTAssertEqual(window.frame.minY, visible.minY) }
        host.rootView = layout(.general, height: 591)
        check(700)
        host.rootView = layout(.general, height: 591, limit: 800)
        check(737)
        let top = window.frame.maxY
        host.rootView = layout(.appearance, height: 109)
        check(255)
        if let visible { XCTAssertEqual(window.frame.maxY, min(top, visible.maxY)) }
    }
}
