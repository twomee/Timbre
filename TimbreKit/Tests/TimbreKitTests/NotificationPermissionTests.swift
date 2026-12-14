import XCTest

@testable import TimbreKit

/// A scripted permission: `status` is what iOS reports; a request answers
/// `grants` and, as iOS does, decides the status once.
final class FakeAuthorizer: NotificationAuthorizing {
    var status: NotificationAuthorization = .notDetermined
    var grants = true
    private(set) var requests = 0

    func authorization() async -> NotificationAuthorization { status }

    func requestAuthorization() async -> Bool {
        requests += 1
        if status == .notDetermined { status = grants ? .allowed : .denied }
        return status == .allowed
    }
}

/// The non-modal "Get notified when new headphones connect" card and when the
/// app asks iOS for permission: only on the user's Allow, or when they turn the
/// setting on; never by itself.
@MainActor
final class NotificationPermissionTests: XCTestCase {
    private var authorizer: FakeAuthorizer!
    private var memory: InMemoryCardMemory!

    override func setUp() {
        super.setUp()
        authorizer = FakeAuthorizer()
        memory = InMemoryCardMemory()
    }

    private func makeModel() -> NotificationPermissionModel {
        NotificationPermissionModel(authorizer: authorizer, memory: memory)
    }

    func testFirstLaunchShowsCardAndNeverAsksByItself() async {
        let model = makeModel()
        XCTAssertFalse(model.showsCard(offerEnabled: true), "unknown until read")
        await model.refresh()
        XCTAssertTrue(model.showsCard(offerEnabled: true))
        XCTAssertFalse(model.showsCard(offerEnabled: false), "the setting off: no card")
        XCTAssertEqual(authorizer.requests, 0, "reading the status never asks")
    }

    func testAllowAsksOnceAndHidesTheCard() async {
        let model = makeModel()
        await model.refresh()
        await model.allow()
        XCTAssertEqual(authorizer.requests, 1)
        XCTAssertEqual(model.authorization, .allowed)
        XCTAssertFalse(model.showsCard(offerEnabled: true))
    }

    func testNotNowIsRememberedAppLocally() async {
        let model = makeModel()
        await model.refresh()
        model.notNow()
        XCTAssertFalse(model.showsCard(offerEnabled: true))
        XCTAssertTrue(memory.cardDismissed)
        let relaunched = makeModel()
        await relaunched.refresh()
        XCTAssertFalse(relaunched.showsCard(offerEnabled: true))
        XCTAssertEqual(authorizer.requests, 0)
    }

    func testTurningTheSettingOnAsksOnlyWhileUndecided() async {
        let model = makeModel()
        await model.refresh()
        await model.offerSettingChanged(false)
        XCTAssertEqual(authorizer.requests, 0, "turning it off never asks")
        await model.offerSettingChanged(true)
        XCTAssertEqual(authorizer.requests, 1)
        await model.offerSettingChanged(true)
        XCTAssertEqual(authorizer.requests, 1, "decided: never asked again")
    }

    func testDeniedShowsNoCardAndExplains() async {
        authorizer.status = .denied
        let model = makeModel()
        await model.refresh()
        XCTAssertFalse(model.showsCard(offerEnabled: true))
        XCTAssertTrue(model.showsDeniedNote(offerEnabled: true))
        XCTAssertFalse(model.showsDeniedNote(offerEnabled: false))
        await model.offerSettingChanged(true)
        XCTAssertEqual(authorizer.requests, 0, "denied: iOS would not ask again")
    }

    func testDeclinedRequestHidesCard() async {
        authorizer.grants = false
        let model = makeModel()
        await model.refresh()
        await model.allow()
        XCTAssertEqual(model.authorization, .denied)
        XCTAssertFalse(model.showsCard(offerEnabled: true))
    }

    func testLiveCardMemoryRoundTrips() {
        let suite = "com.timbreeq.tests.card.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = UserDefaultsNotificationCardMemory(defaults: defaults)
        XCTAssertFalse(live.cardDismissed)
        live.cardDismissed = true
        XCTAssertTrue(UserDefaultsNotificationCardMemory(defaults: defaults).cardDismissed)
    }
}
