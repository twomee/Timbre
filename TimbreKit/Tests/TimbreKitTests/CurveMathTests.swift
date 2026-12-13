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

    // MARK: - Gestures (Task 5)

    private let size = CGSize(width: 320, height: 200)

    func testPointOfAFilterIsItsFreqAndGain() {
        let point = CurveMath.point(freq: 632.455532, gain: 12, in: size)
        XCTAssertEqual(point.x, 160, accuracy: 1e-3)
        XCTAssertEqual(point.y, 50, accuracy: 1e-9)
    }

    func testValueAtLocationIsClampedToFilterLimits() {
        let middle = CurveMath.value(at: CGPoint(x: 160, y: 100), in: size)
        XCTAssertEqual(middle.freq, 632.455532, accuracy: 1e-3)
        XCTAssertEqual(middle.gain, 0, accuracy: 1e-9)
        let outside = CurveMath.value(at: CGPoint(x: -40, y: -40), in: size)
        XCTAssertEqual(outside, CurveValue(freq: 20, gain: 24))
        let empty = CurveMath.value(at: CGPoint(x: 10, y: 10), in: .zero)
        XCTAssertEqual(empty, CurveValue(freq: 20, gain: 0))
    }

    func testDragMovesFromTheGrabbedPointByTheTranslation() {
        let origin = CurveMath.point(freq: 1000, gain: 0, in: size)
        let up = CurveMath.dragged(from: origin, by: CGSize(width: 0, height: -25), in: size)
        XCTAssertEqual(up.freq, 1000, accuracy: 1e-6)
        XCTAssertEqual(up.gain, 6, accuracy: 1e-9)
        let right = CurveMath.dragged(from: origin, by: CGSize(width: 32, height: 0), in: size)
        XCTAssertEqual(right.freq, 1000 * pow(1000, 0.1), accuracy: 1e-6)
        XCTAssertEqual(right.gain, 0, accuracy: 1e-9)
        let far = CurveMath.dragged(from: origin, by: CGSize(width: 900, height: 900), in: size)
        XCTAssertEqual(far.freq, 20000, accuracy: 1e-6)
        XCTAssertEqual(far.gain, -24)
    }

    func testPinchScalesQInverselyAndClamps() {
        XCTAssertEqual(CurveMath.pinchedQ(from: 1, scale: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.pinchedQ(from: 1, scale: 0.5), 2, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.pinchedQ(from: 1, scale: 100), 0.1, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.pinchedQ(from: 2, scale: 0.01), 10, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.pinchedQ(from: 1.5, scale: 0), 1.5, "an unusable scale keeps Q")
        XCTAssertEqual(CurveMath.pinchedQ(from: 1.5, scale: .nan), 1.5)
    }

    func testCrossesZero() {
        XCTAssertTrue(CurveMath.crossesZero(from: -0.5, to: 0.5))
        XCTAssertTrue(CurveMath.crossesZero(from: 2, to: -1))
        XCTAssertTrue(CurveMath.crossesZero(from: 1, to: 0))
        XCTAssertFalse(CurveMath.crossesZero(from: 0, to: 1), "leaving 0 dB is not a crossing")
        XCTAssertFalse(CurveMath.crossesZero(from: 1, to: 2))
        XCTAssertFalse(CurveMath.crossesZero(from: -1, to: -3))
    }

    func testHitTestFindsTheFilterUnderTheFinger() {
        let filters = [
            EQFilter(type: .peak, freq: 100, gain: 0, q: 1),
            EQFilter(type: .peak, freq: 5000, gain: 6, q: 1),
        ]
        let target = CurveMath.point(freq: 5000, gain: 6, in: size)
        let near = CGPoint(x: target.x + 10, y: target.y - 10)
        XCTAssertEqual(CurveMath.filterIndex(at: near, filters: filters, in: size), 1)
        XCTAssertNil(
            CurveMath.filterIndex(at: CGPoint(x: 300, y: 190), filters: filters, in: size))
    }

    func testPassFiltersSitOnTheZeroLineAndDragOnlySideways() {
        let lowPass = EQFilter(type: .lowPass, freq: 1000, gain: 5, q: 0.7)
        XCTAssertEqual(CurveMath.drawnGain(of: lowPass), 0)
        XCTAssertEqual(CurveMath.drawnGain(of: EQFilter(type: .peak, freq: 1, gain: 5, q: 1)), 5)
        let origin = CurveMath.point(freq: 1000, gain: 0, in: size)
        let moved = CurveMath.dragged(
            lowPass, from: origin, by: CGSize(width: 32, height: -50), in: size)
        XCTAssertEqual(moved.gain, 5, "the stored gain is left alone")
        XCTAssertEqual(moved.freq, 1000 * pow(1000, 0.1), accuracy: 1e-6)
        let peak = EQFilter(type: .peak, freq: 1000, gain: 0, q: 1)
        XCTAssertEqual(
            CurveMath.dragged(peak, from: origin, by: CGSize(width: 0, height: -25), in: size)
                .gain, 6, accuracy: 1e-9)
        let filters = [lowPass]
        XCTAssertEqual(CurveMath.filterIndex(at: origin, filters: filters, in: size), 0)
    }
}
