import TimbreStoreObjC
import XCTest

@testable import TimbreKit

/// Several named headphones on one output (a USB-C adapter is one output
/// whatever is plugged into it): the switcher, selecting, adding, renaming,
/// deleting, and each entry's own Custom preset.
@MainActor
final class HeadphonesTests: XCTestCase {
    private var store: FakeStore!
    private var publisher: RecordingPublisher!
    private var outputs: FakeOutputs!
    private var clock: ManualClock!

    private static let adapter = OutputInfo(
        deviceId: "usb.adapter", kind: .usb, displayName: "USB-C Adapter", isCallRoute: false)
    private let dev = adapter.deviceId

    override func setUp() {
        super.setUp()
        store = FakeStore()
        publisher = RecordingPublisher()
        outputs = FakeOutputs(Self.adapter)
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

    private func custom(_ hpId: String?) -> String {
        TMBStore.customPresetId(forDeviceId: dev, headphonesId: hpId)
    }

    private var stored: FakeStore.Profile? { store.profiles[dev] }

    private func entry(_ id: String) -> FakeStore.Headphones? {
        stored?.headphones.first { $0.id == id }
    }

    /// Default plays Bass Boost; "KZ ZSN" (hp.kz) plays its own preset with a correction.
    private func seedTwoHeadphones(active: String? = nil) {
        store.users = [Preset(id: "user.kz", name: "KZ tuning", filters: peaks(3))]
        store.profiles[dev] = .init(
            soundPresetId: "builtin.bass-boost",
            headphones: [
                .init(
                    id: "hp.kz", name: "KZ ZSN", soundPresetId: "user.kz",
                    correction: Correction(model: "KZ ZSN", filters: peaks(2, gain: -2)))
            ],
            activeHeadphones: active)
    }

    // MARK: - The switcher

    func testSwitcherOnlyForWiredUSBOther() {
        let expected: [OutputKind: Bool] = [
            .speaker: false, .bluetooth: false, .wired: true, .usb: true, .other: true,
        ]
        outputs.output = .speaker
        let model = makeModel()
        for (kind, shows) in expected {
            outputs.routeChanged(
                to: OutputInfo(
                    deviceId: "dev.\(kind.rawValue)", kind: kind, displayName: "X",
                    isCallRoute: false))
            XCTAssertEqual(model.showsHeadphonesSwitcher, shows, "\(kind)")
        }
    }

    func testDefaultIsListedFirst() {
        seedTwoHeadphones()
        let model = makeModel()
        XCTAssertEqual(
            model.headphones,
            [HeadphonesInfo(id: nil, name: "Default"), HeadphonesInfo(id: "hp.kz", name: "KZ ZSN")])
        XCTAssertNil(model.activeHeadphonesId)
        XCTAssertEqual(model.activeHeadphonesName, "Default")
    }

    // MARK: - Selecting

    func testSelectReloadsSoundAndCorrectionAndPublishes() {
        seedTwoHeadphones()
        let model = makeModel()
        XCTAssertEqual(model.soundPresetId, "builtin.bass-boost")
        XCTAssertNil(model.correction)
        var activeAtPublish: [String?] = []
        publisher.onPublish = { [unowned self] _ in
            activeAtPublish.append(self.store.profiles[self.dev]?.activeHeadphones)
        }

        model.selectHeadphones("hp.kz")
        XCTAssertEqual(model.activeHeadphonesId, "hp.kz")
        XCTAssertEqual(model.activeHeadphonesName, "KZ ZSN")
        XCTAssertEqual(model.soundPresetId, "user.kz")
        XCTAssertEqual(model.soundPresetName, "KZ tuning")
        XCTAssertEqual(model.soundFilters, peaks(3))
        XCTAssertEqual(model.correction?.model, "KZ ZSN")
        XCTAssertEqual(activeAtPublish, ["hp.kz"], "saved, then published once")
        XCTAssertNil(model.status)

        model.selectHeadphones(nil)
        XCTAssertNil(model.activeHeadphonesId)
        XCTAssertEqual(model.soundPresetId, "builtin.bass-boost")
        XCTAssertNil(model.correction)
        XCTAssertEqual(activeAtPublish, ["hp.kz", nil])
    }

    func testHeadphonesSwitchWithoutCorrectionReturnsToSound() {
        seedTwoHeadphones(active: "hp.kz")
        let model = makeModel()
        model.selectedLayer = .correction
        XCTAssertTrue(model.showsLayerSwitch)
        model.selectHeadphones(nil)  // Default has no correction
        XCTAssertEqual(model.selectedLayer, .sound)
        XCTAssertFalse(model.showsLayerSwitch)
    }

    func testRemoveCorrectionRefusesChangedHeadphones() {
        seedTwoHeadphones(active: "hp.kz")
        let model = makeModel()
        let target = model.correctionTarget
        model.selectHeadphones(nil)
        XCTAssertNotEqual(model.correctionTarget, target)
        XCTAssertEqual(model.removeCorrection(of: target), .staleTarget)
        XCTAssertNotNil(entry("hp.kz")?.correction)
    }

    func testHeadphonesSwitchBetweenTwoWithCorrectionsResetsToSound() {
        seedTwoHeadphones()
        store.profiles[dev]?.correction = Correction(filters: peaks(1))
        let model = makeModel()
        model.selectedLayer = .correction
        model.selectHeadphones("hp.kz")
        XCTAssertNotNil(model.correction)
        XCTAssertEqual(model.selectedLayer, .sound)
    }

    func testSelectingTheActiveOneDoesNothing() {
        seedTwoHeadphones(active: "hp.kz")
        let model = makeModel()
        let requests = publisher.requests
        model.selectHeadphones("hp.kz")
        XCTAssertEqual(publisher.requests, requests)
    }

    func testSelectUnknownGoesToTheStatusLine() {
        seedTwoHeadphones()
        let model = makeModel()
        let before = store.snapshot
        let requests = publisher.requests
        model.selectHeadphones("hp.gone")
        XCTAssertEqual(model.status, .failure(AppModel.Message.headphonesFailed))
        XCTAssertNil(model.activeHeadphonesId)
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(publisher.requests, requests, "nothing changed: nothing to publish")
    }

    /// Review Focus 5: switching headphones mid-drag cancels the gesture, as
    /// an output change does. The edit made so far stays on the old
    /// headphones; nothing of it reaches the new ones.
    func testSelectCancelsLiveGesture() {
        seedTwoHeadphones()
        store.users.append(Preset(id: "user.mine", name: "Mine", filters: peaks(4)))
        store.profiles[dev]?.soundPresetId = "user.mine"
        store.profiles[dev]?.headphones[0].soundPresetId = "builtin.bass-boost"
        let model = makeModel()
        model.selectedFilterIndex = 3
        model.movePoint(3, freq: 500, gain: 6, phase: .began)

        model.selectHeadphones("hp.kz")
        XCTAssertNil(model.selectedFilterIndex)
        XCTAssertEqual(
            store.filters(presetId: "user.mine")?[3].gain, 6, "the edit so far stays on Default")
        let before = store.snapshot
        model.movePoint(3, freq: 700, gain: 9, phase: .changed)
        model.movePoint(3, freq: 800, gain: 10, phase: .ended)
        clock.advance(by: 1)

        XCTAssertEqual(store.snapshot, before, "nothing reaches the new headphones")
        XCTAssertEqual(entry("hp.kz")?.soundPresetId, "builtin.bass-boost")

        // The next gesture edits the new headphones, in their own Custom.
        model.movePoint(3, freq: 250, gain: -2, phase: .began)
        model.movePoint(3, freq: 250, gain: -3, phase: .ended)
        XCTAssertEqual(entry("hp.kz")?.soundPresetId, custom("hp.kz"))
        XCTAssertEqual(store.filters(presetId: custom("hp.kz"))?[3].gain, -3)
        XCTAssertEqual(store.filters(presetId: "user.mine")?[3].gain, 6)
    }

    // MARK: - Adding

    func testAddMakesActiveAndFlat() {
        seedTwoHeadphones()
        let model = makeModel()
        var activeAtPublish: [String?] = []
        publisher.onPublish = { [unowned self] _ in
            activeAtPublish.append(self.store.profiles[self.dev]?.activeHeadphones)
        }

        XCTAssertTrue(model.addHeadphones(named: "  Moondrop Aria \n"))
        let id = try? XCTUnwrap(model.activeHeadphonesId)
        XCTAssertNotNil(id)
        XCTAssertEqual(model.headphones.map(\.name), ["Default", "KZ ZSN", "Moondrop Aria"])
        XCTAssertEqual(model.activeHeadphonesName, "Moondrop Aria")
        XCTAssertEqual(model.soundPresetId, "builtin.flat")
        XCTAssertNil(model.correction)
        XCTAssertEqual(activeAtPublish, [id], "saved, then published")
        // Default keeps what it had.
        XCTAssertEqual(stored?.soundPresetId, "builtin.bass-boost")
    }

    func testAddRefusesABlankName() {
        let model = makeModel()
        let before = store.snapshot
        XCTAssertFalse(model.addHeadphones(named: "  \n"))
        XCTAssertEqual(model.status, .refusal(AppModel.Message.headphonesNameNeeded))
        XCTAssertEqual(store.snapshot, before)
    }

    func testAddClipsALongName() {
        let model = makeModel()
        XCTAssertTrue(model.addHeadphones(named: String(repeating: "n", count: 300)))
        XCTAssertEqual(model.activeHeadphonesName.utf16.count, TextLimits.presetName)
    }

    func testAddFailureGoesToTheStatusLine() {
        store.refusesHeadphonesWrites = true
        let model = makeModel()
        XCTAssertFalse(model.addHeadphones(named: "KZ"))
        XCTAssertEqual(model.status, .failure(AppModel.Message.headphonesFailed))
        XCTAssertEqual(model.headphones.count, 1)
    }

    func testAddCancelsLiveGesture() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles[dev] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        model.movePoint(0, freq: 100, gain: 5, phase: .began)
        XCTAssertTrue(model.addHeadphones(named: "KZ"))
        let before = store.snapshot
        model.movePoint(0, freq: 100, gain: 9, phase: .ended)
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(store.filters(presetId: "user.mine")?[0].gain, 5)
    }

    // MARK: - Renaming and deleting

    func testRenameHeadphones() {
        seedTwoHeadphones()
        let model = makeModel()
        XCTAssertTrue(model.renameHeadphones("hp.kz", to: "  KZ ZS10 "))
        XCTAssertEqual(model.headphones.map(\.name), ["Default", "KZ ZS10"])
        XCTAssertEqual(entry("hp.kz")?.name, "KZ ZS10")

        XCTAssertFalse(model.renameHeadphones("hp.kz", to: " "))
        XCTAssertEqual(model.status, .refusal(AppModel.Message.headphonesNameNeeded))
        XCTAssertFalse(model.renameHeadphones("hp.gone", to: "X"))
        XCTAssertEqual(model.status, .failure(AppModel.Message.headphonesFailed))
    }

    func testDeleteActiveShowsDefault() {
        seedTwoHeadphones(active: "hp.kz")
        store.users.append(Preset(id: custom("hp.kz"), name: "Custom", filters: peaks(1)))
        store.profiles[dev]?.headphones[0].soundPresetId = custom("hp.kz")
        let model = makeModel()
        XCTAssertEqual(model.soundPresetId, custom("hp.kz"))
        let requests = publisher.requests

        XCTAssertTrue(model.deleteHeadphones("hp.kz"))
        XCTAssertNil(model.activeHeadphonesId)
        XCTAssertEqual(model.headphones, [HeadphonesInfo(id: nil, name: "Default")])
        XCTAssertEqual(model.activeHeadphonesName, "Default")
        XCTAssertEqual(model.soundPresetId, "builtin.bass-boost")
        XCTAssertNil(model.correction)
        XCTAssertFalse(store.users.contains { $0.id == custom("hp.kz") }, "its Custom went too")
        XCTAssertFalse(model.presets.contains { $0.id == custom("hp.kz") })
        XCTAssertGreaterThan(publisher.requests, requests)

        XCTAssertFalse(model.deleteHeadphones("hp.kz"))
        XCTAssertEqual(model.status, .failure(AppModel.Message.headphonesFailed))
    }

    func testDeleteInactiveKeepsTheActive() {
        seedTwoHeadphones()
        let model = makeModel()
        XCTAssertTrue(model.addHeadphones(named: "Other"))
        let other = model.activeHeadphonesId
        XCTAssertTrue(model.deleteHeadphones("hp.kz"))
        XCTAssertEqual(model.activeHeadphonesId, other)
        XCTAssertEqual(model.headphones.map(\.name), ["Default", "Other"])
    }

    // MARK: - Each headphones entry's own Custom (Task 3 review, I1)

    func testEditingBuiltinOnHeadphonesWritesItsOwnCustom() {
        seedTwoHeadphones(active: "hp.kz")
        store.profiles[dev]?.headphones[0].soundPresetId = "builtin.bass-boost"
        store.profiles[dev]?.soundPresetId = custom(nil)
        store.users.append(Preset(id: custom(nil), name: "Custom", filters: peaks(2)))
        let model = makeModel()

        model.movePoint(0, freq: 40, gain: 4, phase: .ended)
        XCTAssertEqual(entry("hp.kz")?.soundPresetId, custom("hp.kz"))
        XCTAssertEqual(store.filters(presetId: custom("hp.kz"))?[0].gain, 4)
        XCTAssertEqual(model.soundPresetName, "Custom")
        // Default's Custom is untouched and still Default's.
        XCTAssertEqual(stored?.soundPresetId, custom(nil))
        XCTAssertEqual(store.filters(presetId: custom(nil)), peaks(2))
    }

    func testPresetListShowsOnlyTheActiveHeadphonesCustom() {
        seedTwoHeadphones(active: "hp.kz")
        store.profiles[dev]?.headphones.append(.init(id: "hp.b", name: "B"))
        store.users += [
            Preset(id: custom(nil), name: "Custom", filters: peaks(1)),
            Preset(id: custom("hp.kz"), name: "Custom", filters: peaks(1)),
            Preset(id: custom("hp.b"), name: "Custom", filters: peaks(1)),
            Preset(
                id: TMBStore.customPresetId(forDeviceId: "other", headphonesId: nil),
                name: "Custom", filters: peaks(1)),
        ]
        let model = makeModel()
        let userIds = { model.presets.filter { !$0.isBuiltin }.map(\.id) }
        XCTAssertEqual(userIds(), ["user.kz", custom("hp.kz")])

        model.selectHeadphones("hp.b")
        XCTAssertEqual(userIds(), ["user.kz", custom("hp.b")])
        model.selectHeadphones(nil)
        XCTAssertEqual(userIds(), ["user.kz", custom(nil)])
    }

    // MARK: - Find and the Outputs detail

    func testFindApplyTitleNamesHeadphones() {
        seedTwoHeadphones(active: "hp.kz")
        let model = makeModel()
        XCTAssertEqual(model.applyCorrectionTitle, "Apply to USB-C Adapter · KZ ZSN")
        model.selectHeadphones(nil)
        XCTAssertEqual(model.applyCorrectionTitle, "Apply to USB-C Adapter")
    }

    func testRememberedOutputListsItsHeadphones() {
        seedTwoHeadphones(active: "hp.kz")
        store.seen = [
            RememberedOutput(
                deviceId: dev, kind: .usb, displayName: "USB-C Adapter", lastSeen: Date())
        ]
        outputs.output = .speaker
        let model = makeModel()
        let state = model.remembered.first { $0.id == dev }
        XCTAssertEqual(
            state?.headphones,
            [HeadphonesInfo(id: nil, name: "Default"), HeadphonesInfo(id: "hp.kz", name: "KZ ZSN")])
        XCTAssertEqual(state?.activeHeadphonesId, "hp.kz")
        XCTAssertEqual(state?.soundPresetName, "KZ tuning", "the active headphones' layers")
        XCTAssertEqual(state?.correction?.model, "KZ ZSN")
    }
}
