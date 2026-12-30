import CoreAudio
import XCTest
@testable import HoldMicAudio
import HoldMicCore

final class InventoryTests: XCTestCase {
    func testCountChannelsAcrossBuffersAndRejectTruncation() throws {
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(list.unsafeMutablePointer) }
        list[0].mNumberChannels = 1
        list[1].mNumberChannels = 2
        let bytes = AudioBufferList.sizeInBytes(maximumBuffers: 2)
        XCTAssertEqual(try Hardware.channels(list.unsafeMutablePointer, bytes: bytes), 3)
        XCTAssertThrowsError(try Hardware.channels(list.unsafeMutablePointer, bytes: bytes - 1))
    }

    func testControlNeedsMainOrEveryInputChannel() {
        XCTAssertTrue(Hardware.supportsControl(channels: 2) { $0 == 0 })
        XCTAssertTrue(Hardware.supportsControl(channels: 2) { $0 == 1 || $0 == 2 })
        XCTAssertFalse(Hardware.supportsControl(channels: 2) { $0 == 1 })
        XCTAssertFalse(Hardware.supportsControl(channels: 1) { _ in false })
        XCTAssertFalse(Hardware.supportsControl(channels: 0) { _ in true })
    }
}
