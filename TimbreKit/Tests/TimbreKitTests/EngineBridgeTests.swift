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
        let both = EngineBridge.responseDb(
            correction: [peak6], correctionPreamp: 0, sound: [peak6], autoPreamp: false,
            manualPreamp: 0, at: [1000])
        XCTAssertEqual(both[0], 12.0, accuracy: 0.05)
    }

    func testManualAndCorrectionPreampAdd() {
        let db = EngineBridge.responseDb(
            correction: [], correctionPreamp: -2, sound: [], autoPreamp: false, manualPreamp: -3,
            at: [1000])
        XCTAssertEqual(db[0], -5.0, accuracy: 0.01)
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
}
