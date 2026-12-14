import XCTest

@testable import TimbreKit

final class EngineBridgeTests: XCTestCase {
    private let peak6 = EQFilter(type: .peak, freq: 1000, gain: 6, q: 1, enabled: true)

    func testLogFrequencies() {
        let f = EngineBridge.logFrequencies(count: 5)
        XCTAssertEqual(f.count, 5)
        XCTAssertEqual(f.first!, 20, accuracy: 1e-9)
        XCTAssertEqual(f.last!, 20000, accuracy: 1e-6)
        XCTAssertEqual(f[2], 632.455532, accuracy: 1e-4)
        XCTAssertEqual(EngineBridge.logFrequencies(count: 1), [20])
        XCTAssertEqual(EngineBridge.logFrequencies(count: 0), [])
    }

    func testFlatIsZero() {
        let freqs = EngineBridge.logFrequencies(count: 32)
        let db = EngineBridge.shapeDb(correction: [], sound: [], at: freqs)
        XCTAssertEqual(db.count, 32)
        XCTAssertTrue(db.allSatisfy { abs($0) < 1e-9 })
    }

    func testSinglePeakMatchesC() {
        XCTAssertEqual(
            EngineBridge.shapeDb(correction: [], sound: [peak6], at: [1000])[0], 6.0,
            accuracy: 0.01)
    }

    func testLayersStack() {
        let peak3 = EQFilter(type: .peak, freq: 1000, gain: 3, q: 1, enabled: true)
        let both = EngineBridge.shapeDb(correction: [peak3], sound: [peak3], at: [1000])
        XCTAssertEqual(both[0], 6.0, accuracy: 0.05)
    }

    func testDisabledFiltersIgnored() {
        var off = peak6
        off.enabled = false
        XCTAssertEqual(
            EngineBridge.shapeDb(correction: [off], sound: [off], at: [1000])[0], 0,
            accuracy: 1e-9)
    }

    func testSoundDroppedWhenOverBudget() {
        let correction = (0..<24).map {
            EQFilter(type: .peak, freq: 100 + Double($0) * 700, gain: 0.5, q: 1, enabled: true)
        }
        let db = EngineBridge.shapeDb(correction: correction, sound: [peak6], at: [1000])
        XCTAssertLessThan(db[0], 6)
    }

    // MARK: - The drawn shape (Task 5)

    func testShapeLeavesThePreampOut() {
        let correction = [peak6]
        let shape = EngineBridge.shapeDb(correction: correction, sound: [], at: [1000, 20])
        XCTAssertEqual(shape[0], 6.0, accuracy: 0.01)
        XCTAssertEqual(shape[1], 0.0, accuracy: 0.05)
        let big = EQFilter(type: .peak, freq: 1000, gain: 18, q: 1, enabled: true)
        XCTAssertEqual(
            EngineBridge.shapeDb(correction: [], sound: [big], at: [1000])[0], 18, accuracy: 0.01,
            "the cap lowers the preamp first, which is a level, not a shape")
    }

    func testShapeKeepsTheCapsGainScaling() {
        let huge = Array(
            repeating: EQFilter(type: .peak, freq: 1000, gain: 24, q: 1, enabled: true), count: 3)
        let shape = EngineBridge.shapeDb(correction: [], sound: huge, at: [1000])
        XCTAssertLessThanOrEqual(shape[0], 12 + 25.5)
        XCTAssertGreaterThan(shape[0], 30)
    }

    func testShapeIsFlatWithoutFilters() {
        let shape = EngineBridge.shapeDb(correction: [], sound: [], at: [20, 1000, 20000])
        XCTAssertEqual(shape, [0, 0, 0])
    }
}
