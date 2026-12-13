import XCTest

@testable import TimbreKit

final class TextLimitsTests: XCTestCase {
    func testLimitsAreTheStoresOwn() {
        XCTAssertEqual(TextLimits.presetName, 64)
        XCTAssertEqual(TextLimits.correctionText, 128)
    }

    func testShortTextIsKept() {
        XCTAssertEqual(TextLimits.clipped("Late night ", to: 64), "Late night ")
    }

    func testLongTextIsCut() {
        XCTAssertEqual(TextLimits.clipped(String(repeating: "a", count: 300), to: 64).count, 64)
    }

    /// Counted in UTF-16 units, as the store counts; a character is never split.
    func testCharacterAtTheLimitIsLeftOutWhole() {
        let text = String(repeating: "e", count: 63) + "🎧tail"
        let clipped = TextLimits.clipped(text, to: 64)
        XCTAssertEqual(clipped, String(repeating: "e", count: 63))
        XCTAssertEqual(TextLimits.clipped("🎧🎧", to: 4), "🎧🎧")
    }
}
