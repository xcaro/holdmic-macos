import XCTest
import AppKit
import HoldMicCore
import HoldMicMac

final class IndicatorTests: XCTestCase {
    func testAllStatusImagesShareOneFrameAndRender() throws {
        let bounds = NSRect(x: 0, y: 0, width: 18, height: 18)
        for state in Indicator.allCases {
            let image = state.statusImage
            XCTAssertEqual(image.size, bounds.size, state.rawValue)
            XCTAssertEqual(image.alignmentRect, bounds, state.rawValue)
            XCTAssertTrue(image.isTemplate, state.rawValue)
            let data = try XCTUnwrap(image.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            let visible = (0..<bitmap.pixelsWide).contains { x in
                (0..<bitmap.pixelsHigh).contains { y in
                    (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5
                }
            }
            XCTAssertTrue(visible, state.rawValue)
        }
    }

    func testMenuSymbolsExistInAppKit() {
        for state in Indicator.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil), state.symbol)
        }
    }

    func testEmptySelectionStartsIdleAndLooksDifferentFromLive() throws {
        let initial = Indicator(intent: .standby, observed: Snapshot().audio)
        XCTAssertEqual(initial, .idle)
        XCTAssertEqual(initial.symbol, "mic")
        XCTAssertNotEqual(try XCTUnwrap(initial.statusImage.tiffRepresentation),
                          try XCTUnwrap(Indicator.live.statusImage.tiffRepresentation))
        XCTAssertEqual(Indicator(intent: .live, observed: .idle), .idle)
        XCTAssertEqual(Indicator(intent: .muted, observed: .idle), .idle)
    }

    func testDistinctShapesAndHardwareConfirmation() {
        XCTAssertEqual(Set(Indicator.allCases.map(\.symbol)).count, Indicator.allCases.count)
        XCTAssertEqual(Indicator(intent: .live, observed: .live), .live)
        XCTAssertEqual(Indicator(intent: .standby, observed: .muted), .standby)
        XCTAssertEqual(Indicator(intent: .muted, observed: .muted), .muted)
        XCTAssertEqual(Indicator(intent: .blocked, observed: .muted), .blocked)
        XCTAssertEqual(Indicator(intent: .disabled, observed: .disabled), .disabled)
        XCTAssertEqual(Indicator(intent: .blocked, observed: .live), .error)
        XCTAssertEqual(Indicator(intent: .muted, observed: .error(["USB"])), .error)
        XCTAssertEqual(Indicator(intent: .live, observed: .muted), .error)
        XCTAssertEqual(Indicator(intent: .standby, observed: .noDevice), .noDevice)
    }
}
