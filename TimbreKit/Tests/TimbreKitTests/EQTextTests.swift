import XCTest

@testable import TimbreKit

final class EQTextTests: XCTestCase {
    func testDescribesThePeakAsTheMockupShowsIt() {
        let filter = EQFilter(type: .peak, freq: 6570, gain: 3.6, q: 0.38)
        XCTAssertEqual(EQText.title(filter), "Peak · 6.57 kHz")
        XCTAssertEqual(EQText.values(filter), "+3.6 dB Q 0.38")
        XCTAssertEqual(EQText.describe(filter), "Peak · 6.57 kHz +3.6 dB Q 0.38")
    }

    func testFrequencyFormatting() {
        XCTAssertEqual(EQText.frequency(32), "32.0 Hz")
        XCTAssertEqual(EQText.frequency(125), "125 Hz")
        XCTAssertEqual(EQText.frequency(999.6), "1.00 kHz")
        XCTAssertEqual(EQText.frequency(1000), "1.00 kHz")
        XCTAssertEqual(EQText.frequency(16000), "16.0 kHz")
    }

    func testGainHasASignAndNoNegativeZero() {
        XCTAssertEqual(EQText.gain(-2), "-2.0 dB")
        XCTAssertEqual(EQText.gain(-0.04), "0.0 dB")
        XCTAssertEqual(EQText.gain(0), "0.0 dB")
        XCTAssertEqual(EQText.gain(24), "+24.0 dB")
    }

    func testTypeNamesAndPassFiltersShowNoGain() {
        XCTAssertEqual(
            FilterType.allCases.map(EQText.typeName),
            ["Peak", "Low shelf", "High shelf", "Low pass", "High pass"])
        let lowPass = EQFilter(type: .lowPass, freq: 12000, gain: 5, q: 0.7071)
        XCTAssertEqual(EQText.describe(lowPass), "Low pass · 12.0 kHz Q 0.71")
    }

    func testFilterCounts() {
        XCTAssertEqual(EQText.filterCount(0), "0 filters")
        XCTAssertEqual(EQText.filterCount(1), "1 filter")
        XCTAssertEqual(EQText.filterCount(10), "10 filters")
    }

    func testCorrectionName() {
        XCTAssertEqual(EQText.correctionName(nil), "None")
        let named = Correction(source: "AutoEq · crinacle", filters: [])
        XCTAssertEqual(EQText.correctionName(named), "AutoEq · crinacle")
        let blank = Correction(source: "  ", filters: [])
        XCTAssertEqual(EQText.correctionName(blank), "Imported")
    }

    func testFooterCountsTheBudget() {
        let boosted = [EQFilter(type: .peak, freq: 100, gain: 3, q: 1)]
        let flat = [EQFilter(type: .peak, freq: 200, gain: 0, q: 1)]
        XCTAssertEqual(EQText.budgetTotal(correction: boosted, sound: boosted + flat), 2)
        XCTAssertEqual(
            EQText.footer(total: 2), "Tap a layer to edit its points on the curve. 2 of 24 filters."
        )
    }

    func testCallNotice() {
        XCTAssertEqual(EQText.callNotice, "Changes apply after the call.")
    }
}
