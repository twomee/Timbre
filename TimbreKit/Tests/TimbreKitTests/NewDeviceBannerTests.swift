import XCTest

@testable import TimbreKit

/// The EQ tab's "No correction for <name> yet" banner (Review Focus 5) and the
/// new-device setting it follows.
@MainActor
final class NewDeviceBannerTests: XCTestCase {
    private static let dongle = OutputInfo(
        deviceId: "usb/aria", kind: .usb, displayName: "Moondrop Dongle", isCallRoute: false)

    private var store: FakeStore!
    private var publisher: RecordingPublisher!
    private var outputs: FakeOutputs!
    private var clock: ManualClock!
    private var dismissals: InMemoryBannerDismissals!

    override func setUp() {
        super.setUp()
        store = FakeStore()
        publisher = RecordingPublisher()
        outputs = FakeOutputs(Self.dongle)
        clock = ManualClock()
        dismissals = InMemoryBannerDismissals()
        publisher.route = { [unowned self] in self.outputs.output }
    }

    private func makeModel() -> AppModel {
        AppModel(
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock,
            dismissals: dismissals)
    }

    func testBannerHiddenWithCorrectionSpeakerOrDismissed() {
        let model = makeModel()
        XCTAssertTrue(model.showsNewDeviceBanner, "a new adapter with no correction")
        XCTAssertEqual(model.newDeviceBannerName, "Moondrop Dongle")

        // A correction: hidden, and shown again once it is removed.
        let applied = model.applyCorrection(
            ParsedCorrection(
                preampDb: -3, filters: [EQFilter(type: .peak, freq: 1000, gain: 2, q: 1)]),
            source: "AutoEq · crinacle", model: "Aria")
        XCTAssertEqual(applied, .saved)
        XCTAssertFalse(model.showsNewDeviceBanner)
        XCTAssertTrue(model.clearCorrection())
        XCTAssertTrue(model.showsNewDeviceBanner)

        // The speaker and a call route never show it.
        outputs.routeChanged(to: .speaker)
        XCTAssertFalse(model.showsNewDeviceBanner)
        outputs.routeChanged(
            to: OutputInfo(
                deviceId: "bt.CC", kind: .bluetooth, displayName: "Car", isCallRoute: true))
        XCTAssertFalse(model.showsNewDeviceBanner)

        // The setting off hides it everywhere.
        outputs.routeChanged(to: Self.dongle)
        XCTAssertTrue(model.showsNewDeviceBanner)
        model.setOfferCorrectionForNewDevices(false)
        XCTAssertFalse(model.showsNewDeviceBanner)
        model.setOfferCorrectionForNewDevices(true)
        XCTAssertTrue(model.showsNewDeviceBanner)

        // Dismissed: hidden for that device only.
        model.dismissNewDeviceBanner()
        XCTAssertFalse(model.showsNewDeviceBanner)
        outputs.routeChanged(to: .airPods)
        XCTAssertTrue(model.showsNewDeviceBanner, "another device still gets its banner")
    }

    func testBannerDismissPersists() {
        var model: AppModel? = makeModel()
        model?.dismissNewDeviceBanner()
        XCTAssertEqual(dismissals.ids, ["usb/aria"])
        model = nil

        // A relaunch: a new model over the same app-local store.
        let relaunched = makeModel()
        XCTAssertFalse(relaunched.showsNewDeviceBanner)

        // The live store keeps dismissals in its own defaults, by device id.
        let suite = "com.timbreeq.tests.banner.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = UserDefaultsNewDevicePrompt(defaults: defaults)
        XCTAssertFalse(live.isDismissed(deviceId: "usb/aria"))
        live.dismiss(deviceId: "usb/aria")
        live.dismiss(deviceId: "usb/aria")
        let reread = UserDefaultsNewDevicePrompt(defaults: defaults)
        XCTAssertTrue(reread.isDismissed(deviceId: "usb/aria"))
        XCTAssertFalse(reread.isDismissed(deviceId: "bt.AA-BB"))
        XCTAssertEqual(
            defaults.stringArray(forKey: UserDefaultsNewDevicePrompt.dismissedKey), ["usb/aria"])
        live.dismiss(deviceId: "")
        XCTAssertEqual(
            defaults.stringArray(forKey: UserDefaultsNewDevicePrompt.dismissedKey), ["usb/aria"],
            "an empty id is ignored")

        // A wrong type in the defaults reads as nothing dismissed.
        defaults.set("junk", forKey: UserDefaultsNewDevicePrompt.dismissedKey)
        XCTAssertFalse(live.isDismissed(deviceId: "usb/aria"))
    }

    func testBannerDismissalsAreBounded() {
        let suite = "com.timbreeq.tests.banner.cap.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let live = UserDefaultsNewDevicePrompt(defaults: defaults)
        for index in 0..<(UserDefaultsNewDevicePrompt.maxDismissed + 5) {
            live.dismiss(deviceId: "usb/\(index)")
        }
        let stored = defaults.stringArray(forKey: UserDefaultsNewDevicePrompt.dismissedKey) ?? []
        XCTAssertEqual(stored.count, UserDefaultsNewDevicePrompt.maxDismissed)
        XCTAssertFalse(live.isDismissed(deviceId: "usb/0"), "the oldest go first")
        XCTAssertTrue(live.isDismissed(deviceId: "usb/\(stored.count + 4)"))
    }

    func testBannerOpensFindWithName() {
        let model = makeModel()
        let before = model.openFindRequests
        model.findCorrectionFromBanner()
        XCTAssertEqual(model.openFindRequests, before + 1)
        XCTAssertEqual(model.takePendingFind(), "Moondrop Dongle")
        XCTAssertNil(model.takePendingFind(), "taken once")

        // The EQ row's request opens Find with no query.
        model.requestFind()
        XCTAssertEqual(model.takePendingFind(), "")

        // A system name can hold anything: the query is cleaned and capped as a link's.
        let hostile = "\u{202E}Evil\nDAC\u{0007} " + String(repeating: "x", count: 300)
        outputs.routeChanged(
            to: OutputInfo(deviceId: "usb/h", kind: .usb, displayName: hostile, isCallRoute: false))
        model.findCorrectionFromBanner()
        let query = model.takePendingFind() ?? ""
        XCTAssertTrue(query.hasPrefix("Evil DAC x"), query)
        XCTAssertEqual(query.unicodeScalars.count, RootTab.maxFindQuery)
        XCTAssertEqual(model.newDeviceBannerName, query)
        let link = URL(
            string: "timbre://find?q=\(hostile)".addingPercentEncoding(
                withAllowedCharacters: .urlQueryAllowed)!)!
        XCTAssertEqual(RootTab.findQuery(in: link), query, "the same rule as a link")
    }

    func testNotificationLinkGivesTheQuery() {
        XCTAssertEqual(
            NewDeviceNotification.findQuery(userInfo: ["url": "timbre://find?q=KZ%20ZSN%20%26%20Co"]
            ),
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
