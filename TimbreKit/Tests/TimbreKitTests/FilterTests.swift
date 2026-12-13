import XCTest

@testable import TimbreKit

final class FilterTests: XCTestCase {
    func testDictRoundTrip() throws {
        let f = EQFilter(type: .highShelf, freq: 8000, gain: -3, q: 0.9, enabled: false)
        XCTAssertEqual(EQFilter(dict: f.dict), f)
        XCTAssertEqual(f.dict["type"] as? String, "HSC")
    }

    func testDefaultsAndClamps() throws {
        let f = try XCTUnwrap(
            EQFilter(dict: ["type": "PK", "freq": 99999, "gain": 99, "q": 0.001]))
        XCTAssertEqual(f.freq, 20000)
        XCTAssertEqual(f.gain, 24)
        XCTAssertEqual(f.q, 0.1)
        XCTAssertTrue(f.enabled)
        let g = try XCTUnwrap(EQFilter(dict: ["type": "LP", "freq": 5]))
        XCTAssertEqual(g.freq, 20)
        XCTAssertEqual(g.gain, 0)
        XCTAssertEqual(g.q, 0.7071)
    }

    func testRejectsBadDicts() {
        XCTAssertNil(EQFilter(dict: ["type": "XX", "freq": 100]))
        XCTAssertNil(EQFilter(dict: ["freq": 100]))
        XCTAssertNil(EQFilter(dict: ["type": "PK"]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": "100"]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": 100, "gain": "x"]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": Double.nan]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": 100, "q": Double.infinity]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": 100, "enabled": 3]))
        XCTAssertNil(EQFilter(dict: ["type": "PK", "freq": 100, "enabled": "yes"]))
    }

    func testCodable() throws {
        let f = EQFilter(type: .peak, freq: 1000, gain: 1, q: 1, enabled: true)
        let data = try JSONEncoder().encode(f)
        XCTAssertEqual(try JSONDecoder().decode(EQFilter.self, from: data), f)
    }

    func testPresetTenBandDetection() {
        let freqs = [32.0, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
        let ten = freqs.map { EQFilter(type: .peak, freq: $0, gain: 1, q: 1.41, enabled: true) }
        XCTAssertTrue(Preset(id: "user.a", name: "A", filters: ten).isTenBand)
        var off = ten
        off[3].freq = 251
        XCTAssertFalse(Preset(id: "user.a", name: "A", filters: off).isTenBand)
        var wrongQ = ten
        wrongQ[0].q = 1.0
        XCTAssertFalse(Preset(id: "user.a", name: "A", filters: wrongQ).isTenBand)
        XCTAssertFalse(Preset(id: "user.a", name: "A", filters: Array(ten.dropLast())).isTenBand)
        XCTAssertTrue(Preset(id: "builtin.flat", name: "Flat", filters: []).isBuiltin)
        XCTAssertFalse(Preset(id: "user.a", name: "A", filters: ten).isBuiltin)
    }

    func testPresetAndCorrectionDicts() throws {
        let f = EQFilter(type: .peak, freq: 1000, gain: 1, q: 1, enabled: true)
        let p = Preset(id: "user.a", name: "A", filters: [f])
        XCTAssertEqual(Preset(dict: p.dict), p)
        XCTAssertNil(Preset(dict: ["id": "user.a"]))

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let c = Correction(
            source: "oratory1990", model: "HD 600", rig: "GRAS", fetchedAt: date, preampDb: -5,
            filters: [f])
        XCTAssertEqual(Correction(dict: c.dict), c)
        XCTAssertNil(Correction(dict: ["preampDb": 1]))
        let minimal = try XCTUnwrap(Correction(dict: ["filters": [f.dict]]))
        XCTAssertEqual(minimal.preampDb, 0)
        XCTAssertNil(minimal.fetchedAt)
    }

    func testCorrectionWithNoEnabledFilterIsIgnored() {
        var off = EQFilter(type: .peak, freq: 1000, gain: 1, q: 1, enabled: true)
        off.enabled = false
        XCTAssertNil(Correction(dict: ["preampDb": -6, "filters": [off.dict]]))
        XCTAssertNil(Correction(dict: ["preampDb": -6, "filters": []]))
    }

    func testCodableClampsAndRejectsNonFinite() throws {
        let json = Data(#"{"type":"PK","freq":99999,"gain":50,"q":0.0,"enabled":true}"#.utf8)
        let f = try JSONDecoder().decode(EQFilter.self, from: json)
        XCTAssertEqual(f.freq, 20000)
        XCTAssertEqual(f.gain, 24)
        XCTAssertEqual(f.q, 0.1)
        let bad = Data(#"{"type":"PK","freq":"x","gain":0,"q":1,"enabled":true}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(EQFilter.self, from: bad))
    }
}
