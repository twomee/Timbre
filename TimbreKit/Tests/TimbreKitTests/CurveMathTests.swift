import XCTest

@testable import TimbreKit

final class CurveMathTests: XCTestCase {
    func testLogAxisRoundTrip() {
        let width = 320.0
        XCTAssertEqual(CurveMath.x(forFreq: 20, width: width), 0, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.x(forFreq: 20000, width: width), width, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.x(forFreq: 632.455532, width: width), width / 2, accuracy: 1e-4)
        for f in [20.0, 55, 100, 1000, 4321, 20000] {
            let x = CurveMath.x(forFreq: f, width: width)
            XCTAssertEqual(CurveMath.freq(forX: x, width: width), f, accuracy: f * 1e-9)
        }
    }

    func testAxisClampsOutOfRange() {
        XCTAssertEqual(CurveMath.x(forFreq: 5, width: 100), 0, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.x(forFreq: 50000, width: 100), 100, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.freq(forX: -10, width: 100), 20, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.freq(forX: 500, width: 100), 20000, accuracy: 1e-6)
    }

    func testDbAxis() {
        XCTAssertEqual(CurveMath.y(forDb: 24, height: 200), 0, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.y(forDb: -24, height: 200), 200, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.y(forDb: 0, height: 200), 100, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.y(forDb: 100, height: 200), 0, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.db(forY: 0, height: 200), 24, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.db(forY: 200, height: 200), -24, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.db(forY: 50, height: 200, range: 12), 6, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.db(forY: -50, height: 200), 24, accuracy: 1e-9)
    }

    func testNearestPointRespectsMaxDistance() {
        let points = [CGPoint(x: 10, y: 10), CGPoint(x: 100, y: 100), CGPoint(x: 105, y: 100)]
        XCTAssertEqual(
            CurveMath.nearestPoint(to: CGPoint(x: 103, y: 101), points: points, maxDistance: 10), 2)
        XCTAssertEqual(
            CurveMath.nearestPoint(to: CGPoint(x: 98, y: 100), points: points, maxDistance: 10), 1)
        XCTAssertNil(
            CurveMath.nearestPoint(to: CGPoint(x: 50, y: 50), points: points, maxDistance: 10))
        XCTAssertNil(CurveMath.nearestPoint(to: .zero, points: [], maxDistance: 10))
    }

    func testGridFrequencies() {
        XCTAssertEqual(CurveMath.gridFrequencies, [100, 1000, 5000, 10000])
        XCTAssertEqual(CurveMath.gridLabels, ["100", "1k", "5k", "10k"])
    }

    func testZeroSizeAndNonFiniteInputsStayFinite() {
        XCTAssertEqual(CurveMath.freq(forX: 5, width: 0), 20)
        XCTAssertEqual(CurveMath.db(forY: 5, height: 0), 0)
        XCTAssertEqual(CurveMath.x(forFreq: .nan, width: 100), 0)
        XCTAssertEqual(CurveMath.x(forFreq: 1000, width: 0), 0)
        XCTAssertEqual(CurveMath.y(forDb: .nan, height: 100), 50)
        XCTAssertEqual(CurveMath.y(forDb: 3, height: 0), 0)
    }
}
