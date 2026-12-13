import XCTest

@testable import TimbreKit

final class FilterBudgetTests: XCTestCase {
    private func peak(_ freq: Double, _ gain: Double, enabled: Bool = true) -> EQFilter {
        EQFilter(type: .peak, freq: freq, gain: gain, q: 1.41, enabled: enabled)
    }

    private func filters(_ n: Int) -> [EQFilter] { (0..<n).map { peak(100 + Double($0), 3) } }

    func testZeroGainPeaksAreFree() {
        let gains: [Double] = [5, 4, 2, 0, 0, 0, 0, 0, 1, 0]
        let bass = gains.enumerated().map { peak(32 * pow(2, Double($0.offset)), $0.element) }
        XCTAssertEqual(FilterBudget.cost(bass), 4)
    }

    func testTinyGainPeaksAreFreeButShelvesAndPassesCount() {
        let list = [
            peak(100, 0.04), peak(200, -0.04), peak(300, 0.05),
            EQFilter(type: .lowShelf, freq: 100, gain: 0, q: 0.7, enabled: true),
            EQFilter(type: .highPass, freq: 30, gain: 0, q: 0.7, enabled: true),
        ]
        XCTAssertEqual(FilterBudget.cost(list), 3)
    }

    func testDisabledFree() {
        XCTAssertEqual(FilterBudget.cost([peak(100, 5, enabled: false)]), 0)
    }

    func testWithinBudget() {
        XCTAssertEqual(FilterBudget.check(correction: filters(20), sound: filters(4)), .ok)
    }

    func testOverBudgetMessage() {
        let result = FilterBudget.check(correction: filters(20), sound: filters(5))
        XCTAssertEqual(result, .over(correction: 20, sound: 5))
        XCTAssertEqual(result.message, "Correction (20) + Sound (5) is more than 24 filters")
    }

    func testOkHasNoMessage() {
        XCTAssertNil(BudgetResult.ok.message)
    }
}
