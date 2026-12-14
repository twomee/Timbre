import XCTest

@testable import TimbreKit

/// Runs background work and main-queue deliveries only when a test says so.
final class ManualExecutor: WorkExecutor {
    private(set) var background: [() -> Void] = []
    private(set) var main: [() -> Void] = []

    func runInBackground(_ work: @escaping () -> Void) { background.append(work) }
    func runOnMain(_ work: @escaping () -> Void) { main.append(work) }

    /// Runs the oldest background job (which queues its delivery on main).
    func runNextBackground() {
        guard !background.isEmpty else { return XCTFail("no background work") }
        background.removeFirst()()
    }

    func drainMain() {
        while !main.isEmpty { main.removeFirst()() }
    }

    /// Background then main until both are empty.
    func runAll() {
        while !background.isEmpty || !main.isEmpty {
            if !background.isEmpty { runNextBackground() }
            drainMain()
        }
    }
}

final class LatestWinsCoalescerTests: XCTestCase {
    private var executor: ManualExecutor!
    private var computed: [Int] = []
    private var delivered: [Int] = []
    private var coalescer: LatestWinsCoalescer<Int, Int>!

    override func setUp() {
        super.setUp()
        executor = ManualExecutor()
        computed = []
        delivered = []
        coalescer = LatestWinsCoalescer(
            executor: executor,
            compute: { [unowned self] in
                self.computed.append($0)
                return $0 * 10
            },
            deliver: { [unowned self] in self.delivered.append($0) })
    }

    func testComputesInTheBackgroundAndDeliversOnMain() {
        coalescer.submit(1)
        XCTAssertEqual(computed, [], "nothing runs on the submitting thread")
        executor.runNextBackground()
        XCTAssertEqual(computed, [1])
        XCTAssertEqual(delivered, [], "delivery waits for the main queue")
        executor.drainMain()
        XCTAssertEqual(delivered, [10])
    }

    func testOnlyOneComputationRunsAndTheLatestWaitingRequestWins() {
        coalescer.submit(1)
        coalescer.submit(2)
        coalescer.submit(3)
        XCTAssertEqual(executor.background.count, 1, "one computation at a time")
        executor.runAll()
        XCTAssertEqual(computed, [1, 3], "2 was replaced by 3 before it started")
        XCTAssertEqual(delivered, [10, 30], "every finished result is shown, in order")
    }

    func testComputeSlowerThanRequestsStillUpdatesEveryRound() {
        // A request arrives during every computation, as in a drag on a slow phone.
        coalescer.submit(0)
        for round in 1...5 {
            coalescer.submit(round)
            executor.runNextBackground()
            executor.drainMain()
            XCTAssertEqual(delivered.count, round, "the curve moves on every computation")
        }
        executor.runAll()
        XCTAssertEqual(delivered.last, 50, "and ends on the latest request")
    }

    func testIdleRequestsEachDeliver() {
        coalescer.submit(1)
        executor.runAll()
        coalescer.submit(2)
        executor.runAll()
        XCTAssertEqual(delivered, [10, 20])
    }

    func testRequestDuringDeliveryHopIsNotLost() {
        coalescer.submit(1)
        executor.runNextBackground()  // done, delivery queued on main
        coalescer.submit(2)  // arrives before the delivery runs
        executor.runAll()
        XCTAssertEqual(computed, [1, 2])
        XCTAssertEqual(delivered, [10, 20])
    }
}

@MainActor
final class CurveModelTests: XCTestCase {
    private let peak6 = EQFilter(type: .peak, freq: 1000, gain: 6, q: 1)

    func testStartsFlatOnA256PointLogGrid() {
        let model = CurveModel(executor: ManualExecutor())
        XCTAssertEqual(CurveModel.pointCount, 256)
        XCTAssertEqual(model.freqs, EngineBridge.logFrequencies(count: 256))
        XCTAssertEqual(model.combined, Array(repeating: 0, count: 256))
        XCTAssertNil(model.correctionOnly)
    }

    func testUpdateComputesBothCurvesOffTheMainThread() {
        let executor = ManualExecutor()
        let model = CurveModel(executor: executor)
        let correction = [EQFilter(type: .peak, freq: 1000, gain: -3, q: 1)]

        model.update(correction: correction, sound: [peak6])
        XCTAssertEqual(model.combined.max(), 0, "nothing changes until the result is delivered")
        executor.runAll()

        let index = nearestIndex(to: 1000, in: model.freqs)
        XCTAssertEqual(model.combined[index], 3, accuracy: 0.1)
        XCTAssertEqual(model.correctionOnly?[index] ?? 0, -3, accuracy: 0.1)
    }

    func testNoCorrectionCurveWithoutAnEnabledCorrection() {
        let executor = ManualExecutor()
        let model = CurveModel(executor: executor)
        var off = peak6
        off.enabled = false
        model.update(correction: [off], sound: [peak6])
        executor.runAll()
        XCTAssertNil(model.correctionOnly)
    }

    func testSameInputIsNotRecomputed() {
        let executor = ManualExecutor()
        let model = CurveModel(executor: executor)
        model.update(correction: [], sound: [peak6])
        executor.runAll()
        model.update(correction: [], sound: [peak6])
        XCTAssertTrue(executor.background.isEmpty)
    }

    private func nearestIndex(to freq: Double, in freqs: [Double]) -> Int {
        freqs.indices.min { abs(log(freqs[$0] / freq)) < abs(log(freqs[$1] / freq)) }!
    }

    func testUnchangedCorrectionCurveIsNotRecomputed() {
        let executor = ManualExecutor()
        var shapes: [(correction: [EQFilter], sound: [EQFilter])] = []
        let model = CurveModel(executor: executor) { correction, sound, freqs in
            shapes.append((correction, sound))
            return EngineBridge.shapeDb(correction: correction, sound: sound, at: freqs)
        }
        let correction = [EQFilter(type: .peak, freq: 1000, gain: -3, q: 1)]

        model.update(correction: correction, sound: [])
        executor.runAll()
        XCTAssertEqual(shapes.count, 2, "combined and correction alone")
        let correctionCurve = model.correctionOnly

        model.update(correction: correction, sound: [peak6])
        executor.runAll()
        XCTAssertEqual(shapes.count, 3, "a Sound edit recomputes only the combined curve")
        XCTAssertEqual(model.correctionOnly, correctionCurve)

        model.update(correction: [], sound: [peak6])
        executor.runAll()
        XCTAssertEqual(shapes.count, 4)
        XCTAssertNil(model.correctionOnly, "no correction, no curve to compute")
    }

    func testCorrectionCurveFollowsTheLatestCorrectionWhileComputing() {
        let executor = ManualExecutor()
        let model = CurveModel(executor: executor)
        let c1 = [EQFilter(type: .peak, freq: 1000, gain: -3, q: 1)]
        let c2 = [EQFilter(type: .peak, freq: 1000, gain: 6, q: 1)]
        model.update(correction: c1, sound: [])
        executor.runAll()
        let c1Curve = model.correctionOnly

        model.update(correction: c2, sound: [])  // runs
        model.update(correction: c1, sound: [peak6])  // waits, back to the shown correction
        executor.runAll()

        XCTAssertEqual(model.correctionOnly, c1Curve)
    }
}
