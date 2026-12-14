import XCTest

@testable import TimbreKit

/// The app's side of the new-device offer: the empty CORRECTION row opens Find
/// searching for the output's name (the one in-app place to find a
/// correction), a tapped notification's link, and the offer setting.
@MainActor
final class NewDeviceOfferTests: XCTestCase {
    private static let dongle = OutputInfo(
        deviceId: "usb/aria", kind: .usb, displayName: "Moondrop Dongle", isCallRoute: false)

    private var store: FakeStore!
    private var publisher: RecordingPublisher!
    private var outputs: FakeOutputs!
    private var clock: ManualClock!

    override func setUp() {
        super.setUp()
        store = FakeStore()
        publisher = RecordingPublisher()
        outputs = FakeOutputs(Self.dongle)
        clock = ManualClock()
        publisher.route = { [unowned self] in self.outputs.output }
    }

    private func makeModel() -> AppModel {
        AppModel(
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock)
    }

    func testEmptyCorrectionRowPrefillsOutputName() {
        let model = makeModel()
        let before = model.openFindRequests
        XCTAssertEqual(model.correctionRowTapped(), .openFind)
        XCTAssertEqual(model.openFindRequests, before + 1)
        XCTAssertEqual(model.takePendingFind(), "Moondrop Dongle")
        XCTAssertNil(model.takePendingFind(), "taken once")

        // The correction sheet's "Replace from Find" opens Find with no query.
        model.requestFind()
        XCTAssertEqual(model.takePendingFind(), "")
    }

    func testPrefilledNameIsCleanedLikeALink() {
        // A system name can hold anything: cleaned and capped as a link's query.
        let hostile = "\u{202E}Evil\nDAC\u{0007} " + String(repeating: "x", count: 300)
        outputs.output = OutputInfo(
            deviceId: "usb/h", kind: .usb, displayName: hostile, isCallRoute: false)
        let model = makeModel()
        model.correctionRowTapped()
        let query = model.takePendingFind() ?? ""
        XCTAssertTrue(query.hasPrefix("Evil DAC x"), query)
        XCTAssertEqual(query.unicodeScalars.count, RootTab.maxFindQuery)
        let link = URL(
            string: "timbre://find?q=\(hostile)".addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed)!)!
        XCTAssertEqual(RootTab.findQuery(in: link), query, "the same rule as a link")
    }

    func testNotificationLinkGivesTheQuery() {
        XCTAssertEqual(
            NewDeviceNotification.findQuery(
                userInfo: ["url": "timbre://find?q=KZ%20ZSN%20%26%20Co"]),
            "KZ ZSN & Co")
        XCTAssertNil(NewDeviceNotification.findQuery(userInfo: ["url": "https://example.com/?q=x"]))
        XCTAssertNil(NewDeviceNotification.findQuery(userInfo: ["url": 42]))
        XCTAssertNil(NewDeviceNotification.findQuery(userInfo: [:]))
    }

    func testOfferSettingIsStoredWithoutPublishing() {
        let model = makeModel()
        XCTAssertTrue(model.globals.offerCorrectionForNewDevices, "on by default")
        publisher.published.removeAll()
        model.setOfferCorrectionForNewDevices(false)
        XCTAssertFalse(store.global.offerCorrectionForNewDevices)
        XCTAssertFalse(model.globals.offerCorrectionForNewDevices)
        XCTAssertNil(model.status)
        clock.advance(by: 1)
        XCTAssertEqual(publisher.published, [], "the engine does not read it")

        store.refusesOfferWrites = true
        model.setOfferCorrectionForNewDevices(true)
        XCTAssertFalse(model.globals.offerCorrectionForNewDevices)
        XCTAssertNotNil(model.status, "a write the store did not keep is reported")
    }
}
