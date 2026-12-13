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
        let db = EngineBridge.responseDb(
            correction: [], correctionPreamp: 0, sound: [], autoPreamp: true, manualPreamp: 0,
            at: freqs)
        XCTAssertEqual(db.count, 32)
        XCTAssertTrue(db.allSatisfy { abs($0) < 1e-9 })
    }

    func testSinglePeakMatchesC() {
        let manual = EngineBridge.responseDb(
            correction: [], correctionPreamp: 0, sound: [peak6], autoPreamp: false, manualPreamp: 0,
            at: [1000])
        XCTAssertEqual(manual[0], 6.0, accuracy: 0.01)
        let auto = EngineBridge.responseDb(
            correction: [], correctionPreamp: 0, sound: [peak6], autoPreamp: true, manualPreamp: 0,
            at: [1000])
        XCTAssertEqual(auto[0], 0.0, accuracy: 0.05)
    }

    func testLayersStack() {
        let peak3 = EQFilter(type: .peak, freq: 1000, gain: 3, q: 1, enabled: true)
        let both = EngineBridge.responseDb(
            correction: [peak3], correctionPreamp: 0, sound: [peak3], autoPreamp: false,
            manualPreamp: 0, at: [1000])
        XCTAssertEqual(both[0], 6.0, accuracy: 0.05)
    }

    func testManualAndCorrectionPreampAdd() {
        let db = EngineBridge.responseDb(
            correction: [peak6], correctionPreamp: -2, sound: [], autoPreamp: false,
            manualPreamp: -3, at: [1000])
        XCTAssertEqual(db[0], 6.0 - 5.0, accuracy: 0.01)
    }

    func testDisabledFiltersIgnored() {
        var off = peak6
        off.enabled = false
        let db = EngineBridge.responseDb(
            correction: [], correctionPreamp: 0, sound: [off], autoPreamp: false, manualPreamp: 0,
            at: [1000])
        XCTAssertEqual(db[0], 0, accuracy: 1e-9)
    }

    func testSoundDroppedWhenOverBudget() {
        let correction = (0..<24).map {
            EQFilter(type: .peak, freq: 100 + Double($0) * 700, gain: 0.5, q: 1, enabled: true)
        }
        let db = EngineBridge.responseDb(
            correction: correction, correctionPreamp: 0, sound: [peak6], autoPreamp: false,
            manualPreamp: 0, at: [1000])
        XCTAssertLessThan(db[0], 6)
    }

    func testDaemonGainCapAppliesInManualMode() {
        let big = EQFilter(type: .peak, freq: 1000, gain: 18, q: 1, enabled: true)
        let db = EngineBridge.responseDb(
            correction: [], correctionPreamp: 0, sound: [big], autoPreamp: false, manualPreamp: 0,
            at: [1000])
        XCTAssertLessThanOrEqual(db[0], 12.0)
        XCTAssertGreaterThan(db[0], 10.0)
    }

    func testIneffectiveCorrectionPreampIsIgnored() {
        var off = peak6
        off.enabled = false
        let allDisabled = EngineBridge.responseDb(
            correction: [off], correctionPreamp: -6, sound: [], autoPreamp: false, manualPreamp: 0,
            at: [1000])
        XCTAssertEqual(allDisabled[0], 0, accuracy: 1e-9)
        let empty = EngineBridge.responseDb(
            correction: [], correctionPreamp: -6, sound: [], autoPreamp: false, manualPreamp: 0,
            at: [1000])
        XCTAssertEqual(empty[0], 0, accuracy: 1e-9)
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
