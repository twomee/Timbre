import XCTest

@testable import TimbreKit

final class PublishThrottleTests: XCTestCase {
    private var clock: ManualClock!
    private var stored = 0
    private var published: [Int] = []
    private var throttle: PublishThrottle!

    override func setUp() {
        super.setUp()
        clock = ManualClock()
        stored = 0
        published = []
        // The action reads the "store" when it runs, as the publisher does.
        throttle = PublishThrottle(clock: clock, scheduler: clock) { [unowned self] in
            self.published.append(self.stored)
        }
    }

    func testThrottleAlwaysPublishesFinalValue() {
        // 10 drag steps 10 ms apart, then the release at 100 ms.
        for step in 1...10 {
            stored = step
            throttle.request(.changed)
            clock.advance(by: 0.010)
        }
        stored = 11
        throttle.request(.ended)
        XCTAssertEqual(published.last, 11, "the release is published at once")
        clock.advance(by: 1)

        XCTAssertLessThanOrEqual(published.count, 5)
        XCTAssertEqual(published.last, 11)
        XCTAssertEqual(clock.pendingCount, 0)
    }

    func testFirstChangePublishesImmediately() {
        stored = 1
        throttle.request(.changed)
        XCTAssertEqual(published, [1])
    }

    func testChangesWithinIntervalCoalesceIntoOneTrailingPublish() {
        throttle.request(.changed)
        stored = 2
        throttle.request(.changed)
        stored = 3
        throttle.request(.changed)
        XCTAssertEqual(published, [0])
        XCTAssertEqual(clock.pendingCount, 1)

        clock.advance(by: PublishThrottle.interval)
        XCTAssertEqual(published, [0, 3])
        XCTAssertEqual(clock.pendingCount, 0)
    }

    func testPublishesAreAtLeastAnIntervalApart() {
        var times: [TimeInterval] = []
        throttle = PublishThrottle(clock: clock, scheduler: clock) { [unowned self] in
            times.append(self.clock.now())
        }
        for _ in 0..<100 {
            throttle.request(.changed)
            clock.advance(by: 0.005)
        }
        clock.advance(by: 1)
        for (earlier, later) in zip(times, times.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later - earlier, PublishThrottle.interval - 1e-9)
        }
        XCTAssertGreaterThan(times.count, 10)
    }

    func testEndedPublishesNowAndCancelsTrailing() {
        throttle.request(.changed)
        stored = 5
        throttle.request(.changed)
        XCTAssertEqual(clock.pendingCount, 1)

        stored = 6
        throttle.request(.ended)
        XCTAssertEqual(published, [0, 6])
        XCTAssertEqual(clock.pendingCount, 0)
        clock.advance(by: 1)
        XCTAssertEqual(published, [0, 6])
    }

    func testChangeAfterIntervalPublishesImmediatelyAgain() {
        throttle.request(.changed)
        clock.advance(by: 0.050)
        stored = 7
        throttle.request(.changed)
        XCTAssertEqual(published, [0, 7])
    }

    func testBeganIsThrottledLikeChanged() {
        throttle.request(.began)
        stored = 8
        throttle.request(.began)
        XCTAssertEqual(published, [0])
        clock.advance(by: PublishThrottle.interval)
        XCTAssertEqual(published, [0, 8])
    }
}
