import XCTest

@testable import TimbreKit

/// What a drag costs: the store is written (and `presets.user` decoded) only
/// when the throttle publishes and at the release, never once per touch event.
/// Between those, the edit lives in the model's memory.
@MainActor
final class AppModelDragCostTests: XCTestCase {
    private var store: FakeStore!
    private var publisher: RecordingPublisher!
    private var outputs: FakeOutputs!
    private var clock: ManualClock!

    override func setUp() {
        super.setUp()
        store = FakeStore()
        publisher = RecordingPublisher()
        outputs = FakeOutputs(.speaker)
        clock = ManualClock()
        publisher.route = { [unowned self] in self.outputs.output }
    }

    private func makeModel() -> AppModel {
        AppModel(
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock,
            dismissals: InMemoryBannerDismissals())
    }

    private func peaks(_ count: Int, gain: Double = 3) -> [EQFilter] {
        (0..<count).map { EQFilter(type: .peak, freq: 100 + Double($0) * 10, gain: gain, q: 1) }
    }

    private func storedSound(_ deviceId: String) -> [EQFilter]? {
        store.profiles[deviceId]?.soundPresetId.flatMap { store.filters(presetId: $0) }
    }

    /// N events in 100 ms, as a 120 Hz ProMotion drag delivers them, then the release.
    private func drag(
        _ model: AppModel, events: Int, over window: TimeInterval = 0.1, index: Int = 0
    ) {
        model.movePoint(index, freq: 200, gain: 0.5, phase: .began)
        for step in 1...events {
            clock.advance(by: window / Double(events))
            model.movePoint(index, freq: 200, gain: Double(step) / 10, phase: .changed)
        }
    }

    func testDragWritesTheStoreOnlyWhenTheThrottlePublishes() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        let writesBefore = store.layerWrites
        let publishesBefore = publisher.requests

        drag(model, events: 100)
        let publishesDuringDrag = publisher.requests - publishesBefore
        let writesDuringDrag = store.layerWrites - writesBefore
        model.movePoint(0, freq: 200, gain: 10, phase: .ended)

        XCTAssertLessThanOrEqual(publishesDuringDrag, 5, "30 per second at most")
        XCTAssertLessThanOrEqual(
            writesDuringDrag, publishesDuringDrag, "a write only when a publish goes out")
        XCTAssertLessThanOrEqual(
            store.layerWrites - writesBefore, publishesDuringDrag + 1,
            "the throttle's publishes plus the release, not one per event")
        XCTAssertEqual(storedSound("speaker")?[0].gain, 10, "the release is stored")
    }

    func testCorrectionDragWritesTheStoreOnlyWhenTheThrottlePublishes() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(3)))
        let model = makeModel()
        model.selectedLayer = .correction
        let writesBefore = store.layerWrites
        let publishesBefore = publisher.requests

        drag(model, events: 100)
        model.movePoint(0, freq: 200, gain: -4, phase: .ended)

        let publishes = publisher.requests - publishesBefore
        XCTAssertLessThanOrEqual(store.layerWrites - writesBefore, publishes + 1)
        XCTAssertLessThanOrEqual(store.layerWrites - writesBefore, 6)
        XCTAssertEqual(store.profiles["speaker"]?.correction?.filters[0].gain, -4)
    }

    func testDragDecodesUserPresetsOncePerWriteNotPerEvent() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        let decodesBefore = store.userPresetDecodes
        let writesBefore = store.layerWrites

        drag(model, events: 100)
        model.movePoint(0, freq: 200, gain: 10, phase: .ended)

        let writes = store.layerWrites - writesBefore
        XCTAssertGreaterThan(writes, 0)
        XCTAssertLessThanOrEqual(
            store.userPresetDecodes - decodesBefore, writes, "one decode per stored change")
    }

    func testEventsBetweenPublishesUpdateTheModelAtOnce() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 200, gain: 1, phase: .began)  // published and stored at once
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 300, gain: 2, phase: .changed)  // within the interval

        XCTAssertEqual(model.soundFilters[0].gain, 2, "the curve follows every event")
        XCTAssertEqual(model.soundFilters[0].freq, 300)
        XCTAssertEqual(storedSound("speaker")?[0].gain, 1, "the store waits for the publish")

        clock.advance(by: PublishThrottle.interval)
        XCTAssertEqual(storedSound("speaker")?[0].gain, 2, "the trailing publish stores it first")
        XCTAssertEqual(publisher.published.count, 2)
    }

    func testRouteChangeMidDragSavesTheDragOnTheOldDevice() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 200, gain: 1, phase: .began)
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 200, gain: 7, phase: .changed)  // not stored yet

        outputs.routeChanged(to: .airPods)

        XCTAssertEqual(storedSound("speaker")?[0].gain, 7, "the edit stays on the speaker")
        XCTAssertNil(store.profiles["bt.AA-BB"], "nothing reaches the new device")
        clock.advance(by: 1)
        XCTAssertEqual(storedSound("speaker")?[0].gain, 7)
    }

    func testAnotherActionMidDragKeepsTheDrag() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 200, gain: 1, phase: .began)
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 200, gain: 7, phase: .changed)

        model.toggleEnabled()

        XCTAssertEqual(model.soundFilters[0].gain, 7)
        XCTAssertEqual(storedSound("speaker")?[0].gain, 7)
    }

    func testReloadMidDragKeepsTheDrag() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 200, gain: 1, phase: .began)
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 200, gain: 7, phase: .changed)

        model.reload()  // the app became active

        XCTAssertEqual(model.soundFilters[0].gain, 7)
        XCTAssertEqual(storedSound("speaker")?[0].gain, 7)
    }

    func testFailedWriteAtPublishShowsAndRestoresTheStoredValue() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(3)))
        let model = makeModel()
        model.selectedLayer = .correction
        store.refusesCorrections = true

        model.movePoint(0, freq: 200, gain: 9, phase: .began)

        XCTAssertEqual(model.status?.isFailure, true)
        XCTAssertEqual(model.correction?.filters[0].gain, 3, "the model shows what is stored")
    }

    // MARK: - An edit that changes nothing (review M7)

    func testGestureStartAtTheCurrentValueWritesAndPublishesNothing() {
        let model = makeModel()  // the speaker plays the Flat built-in
        let filter = model.soundFilters[0]
        let before = store.snapshot

        model.movePoint(0, freq: filter.freq, gain: filter.gain, phase: .began)
        model.movePoint(0, freq: filter.freq, gain: filter.gain, phase: .ended)
        model.setQ(0, q: filter.q, phase: .began)
        model.setQ(0, q: filter.q, phase: .ended)

        XCTAssertEqual(
            store.snapshot, before, "no Custom fork for a pinch that ends where it began")
        XCTAssertEqual(publisher.requests, 0)
        XCTAssertEqual(model.soundPresetId, "builtin.flat")
    }

    func testGestureThatReturnsToItsStartStillStoresTheRelease() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 100, gain: 3, phase: .began)  // the start value: nothing
        model.movePoint(0, freq: 100, gain: 8, phase: .changed)  // stored and published
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 100, gain: 5, phase: .changed)  // in memory
        model.movePoint(0, freq: 100, gain: 5, phase: .ended)  // same as the last event

        XCTAssertEqual(storedSound("speaker")?[0].gain, 5)
        XCTAssertEqual(publisher.published.count, 2)
    }
}

/// The coalescer the curve runs on never queues work behind a slow computation.
final class CurveCoalescingUnderLoadTests: XCTestCase {
    private final class Log: @unchecked Sendable {
        var values: [Int] = []
    }

    func testManyRequestsDuringOneComputationRunOnlyTheLatest() {
        let executor = ManualExecutor()
        let log = Log()
        let coalescer = LatestWinsCoalescer<Int, Int>(
            executor: executor,
            compute: {
                log.values.append($0)
                return $0
            },
            deliver: { _ in })

        coalescer.submit(0)
        for request in 1...120 { coalescer.submit(request) }  // one second of 120 Hz events
        XCTAssertEqual(executor.background.count, 1, "nothing queued behind the running one")
        executor.runAll()

        XCTAssertEqual(log.values, [0, 120], "the 119 intermediate requests were dropped")
    }
}
