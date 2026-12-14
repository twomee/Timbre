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
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock,
            dismissals: InMemoryBannerDismissals())
    }

    // MARK: - The items

    /// The dynamic items. "Turn EQ off" is the static Info.plist item, there
    /// from install on, so the dynamic list adds only "Turn EQ on".
    func testItemsFollowEnabled() {
        XCTAssertEqual(QuickAction.items(enabled: true), [])
        XCTAssertEqual(QuickAction.items(enabled: false), [.turnOn])
    }

    // MARK: - Info.plist (drift guards)

    private func appInfoPlist() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/Info.plist")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testStaticItemIsTurnOff() throws {
        let items = try XCTUnwrap(
            try appInfoPlist()["UIApplicationShortcutItems"] as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(
            items.first?["UIApplicationShortcutItemType"] as? String, QuickAction.turnOff.rawValue)
        XCTAssertEqual(
            items.first?["UIApplicationShortcutItemTitle"] as? String, QuickAction.turnOff.title)
        XCTAssertEqual(
            items.first?["UIApplicationShortcutItemIconSymbolName"] as? String,
            QuickAction.turnOff.systemImage)
    }

    /// Declared in the plist, so a restored scene session gets it too.
    func testSceneDelegateIsDeclared() throws {
        let manifest = try XCTUnwrap(
            try appInfoPlist()["UIApplicationSceneManifest"] as? [String: Any])
        let configurations = try XCTUnwrap(
            manifest["UISceneConfigurations"] as? [String: [[String: Any]]])
        let app = try XCTUnwrap(configurations["UIWindowSceneSessionRoleApplication"])
        XCTAssertEqual(app.count, 1)
        XCTAssertEqual(app.first?["UISceneDelegateClassName"] as? String, "Timbre.SceneDelegate")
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

    // MARK: - Cold launch: store, then a bounded publish, before the model

    func testColdActionSavesThenPublishesWithinTheBound() {
        let blocking = FakeBlockingPublisher()
        var enabledAtPublish: [Bool] = []
        blocking.onPublish = { [unowned self] in enabledAtPublish.append(store.global.enabled) }

        let result = ColdQuickAction.apply(
            .turnOff, store: store, publisher: blocking, timeout: 0.5)

        XCTAssertEqual(result, .published)
        XCTAssertEqual(enabledAtPublish, [false], "saved before it publishes")
        XCTAssertEqual(blocking.timeouts, [0.5])
    }

    func testColdActionReportsFailureAndTimeout() {
        let blocking = FakeBlockingPublisher()
        blocking.result = .failed
        XCTAssertEqual(
            ColdQuickAction.apply(.turnOff, store: store, publisher: blocking, timeout: 0.5),
            .failed)
        blocking.result = .timedOut
        XCTAssertEqual(
            ColdQuickAction.apply(.turnOn, store: store, publisher: blocking, timeout: 0.5),
            .timedOut)
        XCTAssertTrue(store.global.enabled, "the write stays whatever the publish did")
    }

    func testTheBoundIsAtMostHalfASecond() {
        XCTAssertLessThanOrEqual(ColdQuickAction.publishTimeout, 0.5)
        XCTAssertGreaterThan(ColdQuickAction.publishTimeout, 0)
    }

    /// The model is built after the cold action: it reads the saved state and
    /// publishes nothing of its own on creation.
    func testModelBuiltAfterAColdActionReadsTheSavedState() {
        _ = ColdQuickAction.apply(
            .turnOff, store: store, publisher: FakeBlockingPublisher(), timeout: 0.5)
        let model = makeModel()
        XCTAssertFalse(model.globals.enabled)
        XCTAssertTrue(publisher.published.isEmpty)
    }

    // MARK: - Dispatch (exactly once)

    private var cold: [QuickAction] = []
    private var warm: [QuickAction] = []

    private func makeDispatcher() -> QuickActionDispatcher {
        cold = []
        warm = []
        return QuickActionDispatcher(
            cold: { [unowned self] in cold.append($0) },
            warm: { [unowned self] in warm.append($0) })
    }

    func testColdLaunchIsHandledOnceEvenIfTheSceneSeesItToo() {
        let dispatcher = makeDispatcher()
        XCTAssertTrue(dispatcher.handleLaunch(type: QuickAction.turnOff.rawValue))
        XCTAssertTrue(
            dispatcher.handleSceneConnection(type: QuickAction.turnOff.rawValue),
            "already handled at launch: consumed, not performed again")
        XCTAssertEqual(cold, [.turnOff])
        XCTAssertEqual(warm, [])
    }

    func testSceneConnectionAloneHandlesTheColdLaunch() {
        let dispatcher = makeDispatcher()
        XCTAssertFalse(dispatcher.handleLaunch(type: nil))
        XCTAssertTrue(dispatcher.handleSceneConnection(type: QuickAction.turnOn.rawValue))
        XCTAssertEqual(cold, [.turnOn])
    }

    /// A launch item the scene never echoed must not swallow a later
    /// connection's action (the scene reconnected after a disconnect).
    func testALaunchItemOnlyDedupesTheFirstSceneConnection() {
        let dispatcher = makeDispatcher()
        XCTAssertTrue(dispatcher.handleLaunch(type: QuickAction.turnOff.rawValue))
        XCTAssertFalse(dispatcher.handleSceneConnection(type: nil))
        XCTAssertTrue(dispatcher.handleSceneConnection(type: QuickAction.turnOff.rawValue))
        XCTAssertEqual(cold, [.turnOff, .turnOff])
    }

    func testWarmActionsGoToTheModelEveryTime() {
        let dispatcher = makeDispatcher()
        XCTAssertTrue(dispatcher.handleLaunch(type: QuickAction.turnOff.rawValue))
        XCTAssertTrue(dispatcher.handleWhileRunning(type: QuickAction.turnOn.rawValue))
        XCTAssertTrue(dispatcher.handleWhileRunning(type: QuickAction.turnOff.rawValue))
        XCTAssertEqual(cold, [.turnOff])
        XCTAssertEqual(warm, [.turnOn, .turnOff])
    }

    func testUnknownTypesAreNotHandled() {
        let dispatcher = makeDispatcher()
        XCTAssertFalse(dispatcher.handleLaunch(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleSceneConnection(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleWhileRunning(type: "com.example.other"))
        XCTAssertFalse(dispatcher.handleWhileRunning(type: nil))
        XCTAssertEqual(cold + warm, [])
    }
}

/// A blocking publisher a test sets the result of; records each bound it was given.
final class FakeBlockingPublisher: BlockingPublishing {
    var result: BlockingPublishResult = .published
    var onPublish: (() -> Void)?
    private(set) var timeouts: [TimeInterval] = []

    func publishCurrentOutput(timeout: TimeInterval) -> BlockingPublishResult {
        timeouts.append(timeout)
        onPublish?()
        return result
    }
}
