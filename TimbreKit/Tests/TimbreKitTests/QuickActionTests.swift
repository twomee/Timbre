import XCTest

@testable import TimbreKit

/// The Home Screen quick actions: which one is offered, what performing one
/// writes and publishes, and that a cold launch handles it exactly once.
@MainActor
final class QuickActionTests: XCTestCase {
    private var store: FakeStore!
    private var publisher: RecordingPublisher!
    private var outputs: FakeOutputs!
    private var clock: ManualClock!

    override func setUp() {
        super.setUp()
        store = FakeStore()
        publisher = RecordingPublisher()
        outputs = FakeOutputs(.airPods)
        clock = ManualClock()
        publisher.route = { [unowned self] in self.outputs.output }
    }

    private func makeModel() -> AppModel {
        AppModel(
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock)
    }

    // MARK: - The items

    func testItemsFollowEnabled() {
        XCTAssertEqual(QuickAction.items(enabled: true), [.turnOff])
        XCTAssertEqual(QuickAction.items(enabled: false), [.turnOn])
    }

    func testTypesTitlesAndIcons() {
        XCTAssertEqual(QuickAction.turnOff.rawValue, "com.timbreeq.app.off")
        XCTAssertEqual(QuickAction.turnOn.rawValue, "com.timbreeq.app.on")
        XCTAssertEqual(QuickAction.turnOff.title, "Turn EQ off")
        XCTAssertEqual(QuickAction.turnOn.title, "Turn EQ on")
        XCTAssertEqual(QuickAction.turnOff.systemImage, "speaker.slash.fill")
        XCTAssertEqual(QuickAction.turnOn.systemImage, "speaker.wave.2.fill")
        XCTAssertNil(QuickAction(rawValue: "com.timbreeq.app.unknown"))
    }

    // MARK: - Performing

    func testPerformTurnOffWritesAndPublishesOnce() {
        let model = makeModel()
        var enabledAtPublish: [Bool] = []
        publisher.onPublish = { [unowned self] _ in enabledAtPublish.append(store.global.enabled) }

        model.perform(.turnOff)

        XCTAssertFalse(store.global.enabled)
        XCTAssertFalse(model.globals.enabled)
        XCTAssertEqual(publisher.published, [.airPods], "exactly one publish")
        XCTAssertEqual(enabledAtPublish, [false], "saved before it publishes")
        XCTAssertNil(model.status)
    }

    func testPerformTurnOnWritesAndPublishes() {
        store.global.enabled = false
        let model = makeModel()
        model.perform(.turnOn)
        XCTAssertTrue(store.global.enabled)
        XCTAssertTrue(model.globals.enabled)
        XCTAssertEqual(publisher.published, [.airPods])
    }

    /// Performing an action twice leaves the same state. Each one still
    /// publishes: a quick action is the safety net, so it re-sends the stored
    /// state even when it already matches (a previous publish may have failed).
    func testPerformIsIdempotent() {
        let model = makeModel()
        model.perform(.turnOff)
        model.perform(.turnOff)
        XCTAssertFalse(store.global.enabled)
        XCTAssertFalse(model.globals.enabled)
        XCTAssertEqual(publisher.published, [.airPods, .airPods])
        XCTAssertNil(model.status)
        // Profiles are untouched: only the master switch changes.
        XCTAssertTrue(store.profiles.isEmpty)
    }

    func testPerformPublishFailureGoesToTheStatusLine() {
        publisher.result = false
        let model = makeModel()
        model.perform(.turnOff)
        XCTAssertFalse(store.global.enabled, "the write stays")
        XCTAssertEqual(model.status, .failure(AppModel.Message.publishFailed))
    }

    // MARK: - Dispatch (exactly once)

    func testColdLaunchIsHandledOnceEvenIfTheSceneSeesItToo() {
        var performed: [QuickAction] = []
        let dispatcher = QuickActionDispatcher { performed.append($0) }

        XCTAssertTrue(dispatcher.handleLaunch(type: QuickAction.turnOff.rawValue))
        XCTAssertTrue(
            dispatcher.handleSceneConnection(type: QuickAction.turnOff.rawValue),
            "already handled at launch: consumed, not performed again")
        XCTAssertEqual(performed, [.turnOff])
    }

    func testSceneConnectionAloneHandlesTheColdLaunch() {
        var performed: [QuickAction] = []
        let dispatcher = QuickActionDispatcher { performed.append($0) }
        XCTAssertFalse(dispatcher.handleLaunch(type: nil))
        XCTAssertTrue(dispatcher.handleSceneConnection(type: QuickAction.turnOn.rawValue))
        XCTAssertEqual(performed, [.turnOn])
    }

    func testWarmActionsRunEveryTime() {
        var performed: [QuickAction] = []
        let dispatcher = QuickActionDispatcher { performed.append($0) }
        XCTAssertTrue(dispatcher.handleLaunch(type: QuickAction.turnOff.rawValue))
        XCTAssertTrue(dispatcher.handleWhileRunning(type: QuickAction.turnOn.rawValue))
        XCTAssertTrue(dispatcher.handleWhileRunning(type: QuickAction.turnOff.rawValue))
        XCTAssertEqual(performed, [.turnOff, .turnOn, .turnOff])
    }

    func testUnknownTypesAreNotHandled() {
        var performed: [QuickAction] = []
        let dispatcher = QuickActionDispatcher { performed.append($0) }
        XCTAssertFalse(dispatcher.handleLaunch(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleSceneConnection(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleWhileRunning(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleWhileRunning(type: nil))
        XCTAssertTrue(performed.isEmpty)
    }
}
