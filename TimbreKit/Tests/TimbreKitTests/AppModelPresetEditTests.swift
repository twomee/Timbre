import XCTest

@testable import TimbreKit

/// Rename, delete and remove-correction: the actions behind the chips' and
/// the correction rows' menus. A refusal or failure is reported through
/// `status` (the non-modal line) and by the returned Bool.
@MainActor
final class AppModelPresetEditTests: XCTestCase {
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

    private let peak = EQFilter(type: .peak, freq: 1000, gain: 3, q: 1)

    func testRenameReportsSuccess() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: [peak])]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()

        XCTAssertTrue(model.renamePreset("user.mine", to: " Evening "))

        XCTAssertEqual(model.soundPresetName, "Evening")
        XCTAssertNil(model.status)
        XCTAssertEqual(publisher.published.count, 1)
    }

    func testRenameToABlankNameIsRefusedAndWritesNothing() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: [peak])]
        let model = makeModel()
        let before = store.snapshot

        XCTAssertFalse(model.renamePreset("user.mine", to: "   "))

        XCTAssertEqual(model.status, .refusal("Enter a name for the preset."))
        XCTAssertEqual(store.snapshot, before)
    }

    func testRenameOfAMissingPresetFails() {
        let model = makeModel()
        XCTAssertFalse(model.renamePreset("user.gone", to: "X"))
        XCTAssertEqual(model.status?.isFailure, true)
    }

    func testNamesAreCappedAt64() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: [peak])]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        let long = String(repeating: "n", count: 500)

        model.renamePreset("user.mine", to: long)
        XCTAssertEqual(store.users[0].name.count, 64)

        XCTAssertTrue(model.saveSoundAs(name: long))
        XCTAssertEqual(store.users.last?.name.count, 64)
    }

    func testDeleteReportsSuccessAndFallsBack() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: [peak])]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()

        XCTAssertTrue(model.deletePreset("user.mine"))

        XCTAssertEqual(model.soundPresetId, "builtin.flat")
        XCTAssertFalse(model.presets.contains { $0.id == "user.mine" })
        XCTAssertNil(model.status)
    }

    func testDeleteOfAMissingPresetFails() {
        let model = makeModel()
        XCTAssertFalse(model.deletePreset("user.gone"))
        XCTAssertEqual(model.status?.isFailure, true)
        XCTAssertEqual(publisher.requests, 0)
    }

    func testBlankStoredNameReadsUntitled() {
        store.users = [Preset(id: "user.mine", name: "", filters: [peak])]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        XCTAssertEqual(makeModel().soundPresetName, "Untitled")
    }

    func testRemoveCorrectionOfTheCurrentOutput() {
        store.profiles["speaker"] = .init(correction: Correction(filters: [peak]))
        let model = makeModel()

        XCTAssertTrue(model.clearCorrection())

        XCTAssertNil(model.correction)
        XCTAssertNil(store.correction(deviceId: "speaker"))
        XCTAssertEqual(publisher.published, [.speaker])
    }

    func testRemoveCorrectionOfARememberedOutput() {
        store.seen = [
            RememberedOutput(
                deviceId: "wired", kind: .wired, displayName: "Headphones", lastSeen: Date())
        ]
        store.profiles["wired"] = .init(correction: Correction(filters: [peak]))
        store.profiles["speaker"] = .init(correction: Correction(filters: [peak]))
        let model = makeModel()
        XCTAssertNotNil(model.remembered.first?.correction)

        XCTAssertTrue(model.clearCorrection(deviceId: "wired"))

        XCTAssertNil(store.correction(deviceId: "wired"))
        XCTAssertNil(model.remembered.first?.correction)
        XCTAssertNotNil(model.correction, "the playing output keeps its own")
    }

    func testRemoveCorrectionOfAnUnknownOutputIsIgnored() {
        let model = makeModel()
        let before = store.snapshot
        XCTAssertFalse(model.clearCorrection(deviceId: "nobody"))
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(publisher.requests, 0)
    }

    func testCorrectionTextIsCappedAt128() {
        XCTAssertEqual(CorrectionImport.model(String(repeating: "m", count: 300)).count, 128)
        XCTAssertEqual(CorrectionImport.source(String(repeating: "s", count: 300)).count, 128)
    }
}
