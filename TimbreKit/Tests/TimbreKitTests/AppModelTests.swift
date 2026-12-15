import TimbreStoreObjC
import XCTest

@testable import TimbreKit

@MainActor
final class AppModelTests: XCTestCase {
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
            store: store, publisher: publisher, outputs: outputs, clock: clock, scheduler: clock)
    }

    private func peaks(_ count: Int, gain: Double = 3) -> [EQFilter] {
        (0..<count).map { EQFilter(type: .peak, freq: 100 + Double($0) * 10, gain: gain, q: 1) }
    }

    private func soundId(_ deviceId: String) -> String? { store.profiles[deviceId]?.soundPresetId }

    private func soundFilters(_ deviceId: String) -> [EQFilter]? {
        soundId(deviceId).flatMap { store.filters(presetId: $0) }
    }

    // MARK: - The correction row

    func testEmptyCorrectionRowOpensFind() {
        let model = makeModel()
        XCTAssertNil(model.correction)
        XCTAssertEqual(model.openFindRequests, 0)
        XCTAssertEqual(model.correctionRowTapped(), .openFind)
        XCTAssertEqual(model.openFindRequests, 1, "an empty correction asks for Find")
        XCTAssertEqual(model.selectedLayer, .sound, "and does not select the empty layer")
        XCTAssertEqual(model.correctionRowTapped(), .openFind)
        XCTAssertEqual(model.openFindRequests, 2, "every tap asks again")
    }

    func testCorrectionRowWithCorrectionOpensSheet() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        XCTAssertNotNil(model.correction)
        XCTAssertEqual(model.correctionRowTapped(), .showCorrectionSheet)
        XCTAssertEqual(model.openFindRequests, 0, "the sheet, not Find")
        XCTAssertEqual(model.selectedLayer, .sound, "the row no longer picks the layer")
    }

    func testReplaceFromFindSearchesTheStoredModel() {
        store.profiles["speaker"] = .init(
            correction: Correction(source: "oratory1990", model: "Truthear Zero", filters: peaks(2))
        )
        let model = makeModel()
        model.replaceFromFindTapped()
        XCTAssertEqual(model.openFindRequests, 1)
        XCTAssertEqual(
            model.takePendingFind(), "Truthear Zero", "same headphones, another measurement")
        XCTAssertNotNil(model.correction, "nothing is removed until the new one is applied")
    }

    func testReplaceFromFindWithoutAModelUsesTheRowsQuery() {
        // An imported file has no model: fall back to what the empty row searches.
        let bt = OutputInfo(
            deviceId: "bt.AA-BB", kind: .bluetooth, displayName: "WH-1000XM5", isCallRoute: false)
        outputs.output = bt
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        model.replaceFromFindTapped()
        XCTAssertEqual(model.takePendingFind(), "WH-1000XM5")
    }

    func testReplaceFromFindIgnoresABlankModel() {
        store.profiles["speaker"] = .init(
            correction: Correction(model: " \n ", filters: peaks(2)))
        let model = makeModel()
        XCTAssertEqual(model.replaceSearchQuery, "", "the speaker has no name to search for")
        model.replaceFromFindTapped()
        XCTAssertEqual(model.takePendingFind(), "")
    }

    func testReplaceFromFindCleansTheModelLikeALink() {
        // A stored model came from the network: cleaned and capped as a link's query.
        let hostile = "\u{202E}Zero\u{0007}" + String(repeating: "x", count: 300)
        store.profiles["speaker"] = .init(correction: Correction(model: hostile, filters: peaks(2)))
        let model = makeModel()
        model.replaceFromFindTapped()
        let query = model.takePendingFind() ?? ""
        XCTAssertTrue(query.hasPrefix("Zero"), query)
        XCTAssertEqual(query.unicodeScalars.count, RootTab.maxFindQuery)
    }

    // MARK: - The layer switch

    func testLayerSwitchShownOnlyWithCorrection() {
        let model = makeModel()
        XCTAssertFalse(model.showsLayerSwitch)
        model.applyCorrection(
            ParsedCorrection(preampDb: 0, filters: peaks(2)), source: "AutoEq", model: "X")
        XCTAssertTrue(model.showsLayerSwitch)
        model.clearCorrection()
        XCTAssertFalse(model.showsLayerSwitch)
    }

    func testRemovingCorrectionReturnsToSound() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        model.selectedLayer = .correction
        model.selectedFilterIndex = 0
        XCTAssertTrue(model.clearCorrection())
        XCTAssertEqual(model.selectedLayer, .sound)
        XCTAssertNil(model.selectedFilterIndex)
    }

    func testOutputChangeWithoutCorrectionReturnsToSound() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        model.selectedLayer = .correction
        outputs.output = .airPods
        model.reload()
        XCTAssertEqual(model.selectedLayer, .sound)
    }

    func testPlayingOutputCorrectionRemovedByDeviceIdReturnsToSound() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        model.selectedLayer = .correction
        XCTAssertTrue(model.clearCorrection(deviceId: "speaker"))
        XCTAssertEqual(model.selectedLayer, .sound)
    }

    func testOutputChangeToAnotherWithCorrectionResetsToSound() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(1)))
        let model = makeModel()
        model.selectedLayer = .correction
        outputs.output = .airPods
        model.reload()
        XCTAssertNotNil(model.correction)
        XCTAssertEqual(model.selectedLayer, .sound, "a new target starts on Sound")
    }

    func testReloadOnSameOutputKeepsCorrectionLayer() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        model.selectedLayer = .correction
        model.reload()
        XCTAssertEqual(model.selectedLayer, .correction)
    }

    // MARK: - The correction sheet's target

    func testRemoveCorrectionActsOnTheCapturedTarget() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        let target = model.correctionTarget
        XCTAssertEqual(model.removeCorrection(of: target), .removed)
        XCTAssertNil(model.correction)
    }

    func testRemoveCorrectionRefusesAChangedOutput() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(1)))
        let model = makeModel()
        let target = model.correctionTarget
        outputs.output = .airPods
        model.reload()
        XCTAssertNotEqual(model.correctionTarget, target)
        XCTAssertEqual(model.removeCorrection(of: target), .staleTarget)
        XCTAssertNotNil(model.correction, "the new output's correction is untouched")
        XCTAssertNotNil(store.profiles["bt.AA-BB"]?.correction)
    }

    func testRemoveCorrectionFailureReportsAndKeepsIt() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(2)))
        let model = makeModel()
        store.refusesCorrectionClears = true
        XCTAssertEqual(model.removeCorrection(of: model.correctionTarget), .failed)
        XCTAssertNotNil(model.status)
        XCTAssertNotNil(model.correction)
    }

    // MARK: - Review focus

    func testThrottleAlwaysPublishesFinalValue() {
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "builtin.bass-boost")
        outputs.output = .airPods
        let model = makeModel()
        var publishedGains: [Double] = []
        publisher.onPublish = { [unowned self] _ in
            publishedGains.append(self.soundFilters("bt.AA-BB")?[0].gain ?? .nan)
        }

        for step in 1...10 {
            model.movePoint(0, freq: 32, gain: Double(step), phase: .changed)
            clock.advance(by: 0.010)
        }
        model.movePoint(0, freq: 32, gain: 11, phase: .ended)
        XCTAssertEqual(publishedGains.last, 11, "the release is published at once")
        clock.advance(by: 1)

        XCTAssertLessThanOrEqual(publishedGains.count, 5)
        XCTAssertEqual(publishedGains.last, 11)
        XCTAssertEqual(soundFilters("bt.AA-BB")?[0].gain, 11)
        XCTAssertEqual(model.soundFilters[0].gain, 11)
    }

    func testRouteChangeRetargetsEditing() {
        let model = makeModel()
        XCTAssertEqual(model.output.deviceId, "speaker")
        model.addPoint(at: 1000, gain: 4)
        let speakerSound = soundFilters("speaker")
        XCTAssertNotNil(speakerSound)

        // AirPods connect mid-edit.
        outputs.routeChanged(to: .airPods)
        XCTAssertEqual(model.output, .airPods)
        XCTAssertEqual(soundFilters("speaker"), speakerSound, "the speaker's edit stays saved")
        XCTAssertEqual(model.soundPresetId, "builtin.flat")

        publisher.published.removeAll()
        model.addPoint(at: 2000, gain: -3)
        XCTAssertEqual(soundId("bt.AA-BB"), "user.custom.bt.AA-BB")
        XCTAssertEqual(soundFilters("speaker"), speakerSound)
        XCTAssertEqual(publisher.published, [.airPods])

        // A call on the earpiece: the speaker profile is what gets edited.
        let receiver = TMBOutput(portType: "Receiver", uid: "", name: "Receiver")
        outputs.routeChanged(to: OutputInfo(editableFor: receiver))
        XCTAssertEqual(model.output.deviceId, "speaker")
        XCTAssertTrue(model.output.isCallRoute)
        publisher.published.removeAll()
        model.addPoint(at: 5000, gain: 2)
        XCTAssertEqual(soundFilters("speaker")?.count, (speakerSound?.count ?? 0) + 1)
        XCTAssertEqual(publisher.published, [], "a call route is never published")
    }

    func testAddPointRefusedAtBudget() {
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(20)))
        store.users = [Preset(id: "user.four", name: "Four", filters: peaks(4))]
        store.profiles["bt.AA-BB"]?.soundPresetId = "user.four"
        outputs.output = .airPods
        let model = makeModel()
        let before = store.snapshot

        model.addPoint(at: 3000, gain: 5)

        XCTAssertEqual(model.status?.message, "Correction (20) + Sound (5) is more than 24 filters")
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(publisher.published, [])
        XCTAssertEqual(model.soundFilters.count, 4)
    }

    func testSelectSoundOverBudgetRefused() {
        // Bass Boost costs 4 filters (its 0 dB bands are free): 21 + 4 overflows.
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(21)))
        outputs.output = .airPods
        let model = makeModel()
        let before = store.snapshot

        model.selectSound("builtin.bass-boost")

        XCTAssertEqual(model.status?.message, "Correction (21) + Sound (4) is more than 24 filters")
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(model.soundPresetId, "builtin.flat")
        XCTAssertEqual(publisher.published, [])
    }

    func testEditingBuiltinCreatesCustom() {
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "builtin.bass-boost")
        outputs.output = .airPods
        let model = makeModel()

        model.movePoint(1, freq: 64, gain: -2, phase: .ended)

        let customId = "user.custom.bt.AA-BB"
        XCTAssertEqual(soundId("bt.AA-BB"), customId)
        XCTAssertEqual(store.users.first { $0.id == customId }?.name, "Custom")
        XCTAssertEqual(soundFilters("bt.AA-BB")?[1].gain, -2)
        XCTAssertEqual(soundFilters("bt.AA-BB")?[0].gain, 6, "starts from the built-in")
        XCTAssertEqual(model.soundPresetId, customId)
        XCTAssertTrue(model.presets.contains { $0.id == customId })
        XCTAssertEqual(publisher.published.count, 1)
    }

    func testDeletePresetFallsBack() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.mine")
        outputs.output = .airPods
        let model = makeModel()
        XCTAssertEqual(model.soundPresetId, "user.mine")

        model.deletePreset("user.mine")

        XCTAssertEqual(model.soundPresetId, "builtin.flat")
        XCTAssertFalse(model.presets.contains { $0.id == "user.mine" })
        XCTAssertEqual(publisher.published, [.airPods])
    }

    func testApplyCorrectionStoresAndPublishes() {
        outputs.output = .airPods
        let model = makeModel()
        let parsed = ParsedCorrection(preampDb: -6.5, filters: peaks(5))

        model.applyCorrection(parsed, source: "AutoEq", model: "AirPods Pro")

        let stored = store.correction(deviceId: "bt.AA-BB")
        XCTAssertEqual(stored?.source, "AutoEq")
        XCTAssertEqual(stored?.model, "AirPods Pro")
        XCTAssertEqual(stored?.preampDb, -6.5)
        XCTAssertEqual(stored?.filters, parsed.filters)
        XCTAssertNotNil(stored?.fetchedAt)
        XCTAssertEqual(model.correction, stored)
        XCTAssertEqual(publisher.published, [.airPods])
    }

    func testApplyCorrectionStoresTheRig() {
        outputs.output = .airPods
        let model = makeModel()
        let parsed = ParsedCorrection(preampDb: -2, filters: peaks(2))

        model.applyCorrection(parsed, source: "AutoEq · crinacle", model: "Zeta", rig: "711")

        let stored = store.correction(deviceId: "bt.AA-BB")
        XCTAssertEqual(stored?.source, "AutoEq · crinacle")
        XCTAssertEqual(stored?.rig, "711")
        XCTAssertEqual(stored?.model, "Zeta")
    }

    func testNoRouteShowsSpeaker() {
        outputs.output = OutputInfo(editableFor: nil)
        let model = makeModel()

        XCTAssertEqual(model.output.deviceId, "speaker")
        XCTAssertEqual(model.output.displayName, "iPhone Speaker")
        XCTAssertEqual(model.output.kind, .speaker)
        XCTAssertFalse(model.enabled, "the speaker profile starts disabled")

        model.toggleEnabled()
        XCTAssertEqual(store.profiles["speaker"]?.enabled, true)
        XCTAssertTrue(model.enabled)
        XCTAssertEqual(publisher.published.map(\.deviceId), ["speaker"])
    }

    // MARK: - Sound layer

    func testSelectSoundStoresAndPublishes() {
        outputs.output = .airPods
        let model = makeModel()
        model.selectedFilterIndex = 3

        model.selectSound("builtin.bass-boost")

        XCTAssertEqual(soundId("bt.AA-BB"), "builtin.bass-boost")
        XCTAssertEqual(model.soundPresetId, "builtin.bass-boost")
        XCTAssertEqual(model.soundFilters, store.builtins[1].filters)
        XCTAssertNil(model.selectedFilterIndex)
        XCTAssertEqual(publisher.published, [.airPods])
    }

    func testSelectUnknownSoundRefused() {
        let model = makeModel()
        let before = store.snapshot
        model.selectSound("user.gone")
        XCTAssertNotNil(model.status?.message)
        XCTAssertEqual(store.snapshot, before)
    }

    func testEditingUserPresetEditsItInPlace() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.mine")
        outputs.output = .airPods
        let model = makeModel()

        model.setQ(0, q: 4, phase: .ended)
        model.setType(1, type: .highShelf)

        XCTAssertEqual(soundId("bt.AA-BB"), "user.mine")
        XCTAssertEqual(store.users.count, 1)
        XCTAssertEqual(store.users[0].filters[0].q, 4)
        XCTAssertEqual(store.users[0].filters[1].type, .highShelf)
        XCTAssertEqual(publisher.published.count, 2)
    }

    func testAddPointSelectsItAndClamps() {
        outputs.output = .airPods
        let model = makeModel()

        model.addPoint(at: 50000, gain: 99)

        let added = model.soundFilters.last
        XCTAssertEqual(added?.freq, 20000)
        XCTAssertEqual(added?.gain, 24)
        XCTAssertEqual(added?.type, .peak)
        XCTAssertEqual(model.selectedFilterIndex, model.soundFilters.count - 1)
    }

    func testDeletePointRemovesItAndClearsSelection() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(3))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.mine")
        outputs.output = .airPods
        let model = makeModel()
        model.selectedFilterIndex = 1

        model.deletePoint(1)

        XCTAssertEqual(store.users[0].filters, [peaks(3)[0], peaks(3)[2]])
        XCTAssertNil(model.selectedFilterIndex)
        XCTAssertEqual(publisher.published.count, 1)
    }

    func testInvalidIndexIsIgnored() {
        let model = makeModel()
        let before = store.snapshot
        model.movePoint(42, freq: 100, gain: 1, phase: .ended)
        model.setQ(-1, q: 1, phase: .ended)
        model.setType(99, type: .lowPass)
        model.deletePoint(99)
        XCTAssertEqual(store.snapshot, before)
        XCTAssertEqual(publisher.published, [])
    }

    func testDragOverBudgetIsRefused() {
        // A 0 dB peak is free; raising it would make the 25th filter.
        var sound = peaks(4)
        sound.append(EQFilter(type: .peak, freq: 9000, gain: 0, q: 1))
        store.users = [Preset(id: "user.five", name: "Five", filters: sound)]
        store.profiles["bt.AA-BB"] = .init(
            soundPresetId: "user.five", correction: Correction(filters: peaks(20)))
        outputs.output = .airPods
        let model = makeModel()
        let before = store.snapshot

        model.movePoint(4, freq: 9000, gain: 3, phase: .changed)

        XCTAssertEqual(model.status?.message, "Correction (20) + Sound (5) is more than 24 filters")
        XCTAssertEqual(store.snapshot, before)
    }

    func testSaveRenameAndDeleteUserPreset() {
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "builtin.bass-boost")
        outputs.output = .airPods
        let model = makeModel()

        model.saveSoundAs(name: "  Warm ")
        let id = model.soundPresetId
        XCTAssertTrue(id.hasPrefix("user."))
        XCTAssertEqual(model.presets.last?.name, "Warm")
        XCTAssertEqual(model.presets.last?.filters, store.builtins[1].filters)
        XCTAssertEqual(model.presets.prefix(2).map(\.id), ["builtin.flat", "builtin.bass-boost"])

        model.renamePreset(id, to: "Warmer")
        XCTAssertEqual(model.presets.last?.name, "Warmer")

        model.saveSoundAs(name: "   ")
        XCTAssertNotNil(model.status?.message)
        model.status = nil

        model.renamePreset("user.gone", to: "X")
        XCTAssertNotNil(model.status?.message)
        model.status = nil

        model.deletePreset("user.gone")
        XCTAssertNotNil(model.status?.message)
        XCTAssertEqual(publisher.published.count, 2, "save and rename publish; refusals do not")
    }

    // MARK: - Correction layer

    func testEditingCorrectionEditsItInPlace() {
        let correction = Correction(source: "AutoEq", model: "X", preampDb: -3, filters: peaks(3))
        store.profiles["bt.AA-BB"] = .init(correction: correction)
        outputs.output = .airPods
        let model = makeModel()
        model.selectedLayer = .correction

        model.movePoint(0, freq: 150, gain: -4, phase: .ended)
        model.addPoint(at: 8000, gain: 1)

        let stored = store.correction(deviceId: "bt.AA-BB")
        XCTAssertEqual(stored?.source, "AutoEq")
        XCTAssertEqual(stored?.preampDb, -3)
        XCTAssertEqual(stored?.filters.count, 4)
        XCTAssertEqual(stored?.filters[0].freq, 150)
        XCTAssertEqual(stored?.filters[0].gain, -4)
        XCTAssertEqual(soundId("bt.AA-BB"), nil, "the sound layer is untouched")
        XCTAssertEqual(model.correction, stored)
        XCTAssertEqual(publisher.published.count, 2)
    }

    func testAddingToEmptyCorrectionLayerCreatesOne() {
        outputs.output = .airPods
        let model = makeModel()
        model.selectedLayer = .correction
        model.addPoint(at: 500, gain: 2)
        XCTAssertEqual(store.correction(deviceId: "bt.AA-BB")?.filters.count, 1)
    }

    func testDeletingLastCorrectionPointClearsIt() {
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(1)))
        outputs.output = .airPods
        let model = makeModel()
        model.selectedLayer = .correction

        model.deletePoint(0)

        XCTAssertNil(store.correction(deviceId: "bt.AA-BB"))
        XCTAssertNil(model.correction)
        XCTAssertEqual(publisher.published.count, 1)
    }

    func testApplyCorrectionOverBudgetRefused() {
        store.users = [Preset(id: "user.six", name: "Six", filters: peaks(6))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.six")
        outputs.output = .airPods
        let model = makeModel()
        let before = store.snapshot

        model.applyCorrection(
            ParsedCorrection(preampDb: 0, filters: peaks(20)), source: "AutoEq", model: "M")

        XCTAssertEqual(model.status?.message, "Correction (20) + Sound (6) is more than 24 filters")
        XCTAssertEqual(store.snapshot, before)
    }

    func testApplyCorrectionRefusedByStoreAlerts() {
        outputs.output = .airPods
        let model = makeModel()
        let off = [EQFilter(type: .peak, freq: 100, gain: 3, q: 1, enabled: false)]
        model.applyCorrection(ParsedCorrection(preampDb: 0, filters: off), source: "S", model: "M")
        XCTAssertNotNil(model.status?.message)
        XCTAssertNil(model.correction)
        XCTAssertEqual(publisher.published, [])
    }

    func testImportFlow() throws {
        outputs.output = .airPods
        let model = makeModel()
        let parsed = try CorrectionImport.parse(
            pasted: """
                Preamp: -6.5 dB
                Filter 1: ON LSC Fc 105 Hz Gain -2.5 dB Q 0.70
                Filter 2: ON PK Fc 224 Hz Gain -2.8 dB Q 0.41
                """)

        model.applyCorrection(
            parsed, source: CorrectionImport.source(""),
            model: CorrectionImport.modelName(fromFileName: "HD 600 ParametricEQ.txt"))

        let stored = store.correction(deviceId: "bt.AA-BB")
        XCTAssertEqual(stored?.filters.count, 2)
        XCTAssertEqual(stored?.source, "Imported")
        XCTAssertEqual(stored?.model, "HD 600")
        XCTAssertEqual(model.correction?.filters.count, 2)
        XCTAssertEqual(publisher.published, [.airPods], "exactly one publish")
        XCTAssertNil(model.status)
    }

    @MainActor
    func testSavedThenLaterPublishFailureShowsInStatus() throws {
        outputs.output = .airPods
        publisher.holdsRequests = true
        publisher.result = false
        let model = makeModel()
        let parsed = ParsedCorrection(preampDb: 0, filters: peaks(2))

        let outcome = model.applyCorrection(parsed, source: "S", model: "M")

        XCTAssertEqual(outcome, .saved, "decided before the publish completes")
        let after = CorrectionImport.afterApply(outcome, output: model.output.displayName)
        XCTAssertTrue(after.clearPreview)
        XCTAssertEqual(after.note, "Saved for \(model.output.displayName). See it on the EQ tab")
        XCTAssertNil(model.status, "the publish has not failed yet")

        publisher.runHeld()

        XCTAssertEqual(model.status?.isFailure, true)
        XCTAssertNotNil(model.correction, "still saved")
    }

    func testRefusedOutcomeKeepsPreview() {
        outputs.output = .airPods
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "builtin.bass-boost")
        let model = makeModel()
        let outcome = model.applyCorrection(
            ParsedCorrection(preampDb: 0, filters: peaks(24)), source: "S", model: "M")
        guard case .refused(let message) = outcome else { return XCTFail("expected refusal") }
        XCTAssertEqual(model.status, .refusal(message))
        XCTAssertFalse(CorrectionImport.afterApply(outcome, output: "X").clearPreview)
    }

    func testClearCorrection() {
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(2)))
        outputs.output = .airPods
        let model = makeModel()
        model.selectedLayer = .correction
        model.selectedFilterIndex = 0

        model.clearCorrection()

        XCTAssertNil(store.correction(deviceId: "bt.AA-BB"))
        XCTAssertNil(model.correction)
        XCTAssertNil(model.selectedFilterIndex)
        XCTAssertEqual(publisher.published, [.airPods])
    }

    // MARK: - Outputs and state

    func testForgetRemovesRememberedOutput() {
        let date = Date(timeIntervalSince1970: 1000)
        store.seen = [
            RememberedOutput(
                deviceId: "bt.AA-BB", kind: .bluetooth, displayName: "AirPods", lastSeen: date),
            RememberedOutput(
                deviceId: "wired", kind: .wired, displayName: "Headphones", lastSeen: date),
        ]
        store.profiles["wired"] = .init(enabled: false)
        let model = makeModel()
        XCTAssertEqual(model.rememberedOutputs.count, 2)

        model.forget(deviceId: "wired")

        XCTAssertEqual(model.rememberedOutputs.map(\.deviceId), ["bt.AA-BB"])
        XCTAssertNil(store.profiles["wired"])
    }

    func testForgetCurrentOutputResetsItsState() {
        store.profiles["bt.AA-BB"] = .init(enabled: false, soundPresetId: "builtin.bass-boost")
        outputs.output = .airPods
        let model = makeModel()

        model.forget(deviceId: "bt.AA-BB")

        XCTAssertTrue(model.enabled)
        XCTAssertEqual(model.soundPresetId, "builtin.flat")
        XCTAssertEqual(publisher.published, [.airPods])
    }

    func testChangingLayerClearsSelection() {
        let model = makeModel()
        model.selectedFilterIndex = 2
        model.selectedLayer = .correction
        XCTAssertNil(model.selectedFilterIndex)
    }

    func testPublishFailureShowsAlert() {
        publisher.result = false
        outputs.output = .airPods
        let model = makeModel()
        model.toggleEnabled()
        XCTAssertEqual(
            model.status?.message, "Couldn't apply the change. Try \"Check my setup\" in Settings.")
    }

    func testReloadReadsTheStore() {
        outputs.output = .airPods
        let model = makeModel()
        store.profiles["bt.AA-BB"] = .init(enabled: false, soundPresetId: "builtin.bass-boost")
        model.reload()
        XCTAssertFalse(model.enabled)
        XCTAssertEqual(model.soundPresetId, "builtin.bass-boost")
        XCTAssertEqual(model.soundFilters, store.builtins[1].filters)
    }

    // MARK: - Fix round 1: publishing follows the route

    func testRouteChangeRequestsPublish() {
        let model = makeModel()
        XCTAssertEqual(publisher.requests, 0)

        outputs.routeChanged(to: .airPods)
        XCTAssertEqual(publisher.published, [.airPods])

        // Same device again: nothing to publish.
        model.reload()
        XCTAssertEqual(publisher.requests, 1)

        // A call on the headset (same device, call state flips): skipped; its end publishes.
        var call = OutputInfo.airPods
        call.isCallRoute = true
        outputs.routeChanged(to: call)
        XCTAssertEqual(publisher.requests, 1)
        outputs.routeChanged(to: .airPods)
        XCTAssertEqual(publisher.published, [.airPods, .airPods])
    }

    func testCallRoutePublishesNothing() {
        let receiver = TMBOutput(portType: "Receiver", uid: "", name: "Receiver")
        outputs.output = OutputInfo(editableFor: receiver)
        let model = makeModel()

        model.toggleEnabled()
        model.addPoint(at: 1000, gain: 3)
        model.movePoint(0, freq: 40, gain: 2, phase: .began)
        model.movePoint(0, freq: 40, gain: 3, phase: .ended)

        XCTAssertEqual(store.profiles["speaker"]?.enabled, true, "edits are stored")
        XCTAssertEqual(publisher.requests, 0)
    }

    func testPublishesGoThroughTheCoalescingEntryPoint() {
        // A drag on the speaker while the publish lock is busy, then AirPods connect.
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        publisher.holdsRequests = true
        let model = makeModel()
        model.movePoint(0, freq: 100, gain: 1, phase: .began)
        for step in 2...10 {
            clock.advance(by: 0.040)
            model.movePoint(0, freq: 100, gain: Double(step), phase: .changed)
        }
        model.movePoint(0, freq: 100, gain: 11, phase: .ended)
        outputs.routeChanged(to: .airPods)
        XCTAssertGreaterThan(publisher.requests, 2)

        publisher.runHeld()

        // One publish, of the output actually playing: never the old device's config.
        XCTAssertEqual(publisher.published, [.airPods])
        XCTAssertEqual(soundFilters("speaker")?[0].gain, 11, "the drag stays on the speaker")
    }

    // MARK: - Fix round 1: gestures across a route change

    func testRouteChangeCancelsLiveGesture() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(4))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "builtin.bass-boost")
        let model = makeModel()
        model.movePoint(3, freq: 500, gain: 6, phase: .began)
        XCTAssertEqual(soundFilters("speaker")?[3].gain, 6)

        outputs.routeChanged(to: .airPods)
        let before = store.snapshot
        model.movePoint(3, freq: 700, gain: 9, phase: .changed)
        model.movePoint(3, freq: 800, gain: 10, phase: .ended)

        XCTAssertEqual(store.snapshot, before, "nothing reaches the new device")
        XCTAssertEqual(soundId("bt.AA-BB"), "builtin.bass-boost")

        // The next gesture edits the AirPods.
        model.movePoint(3, freq: 250, gain: -2, phase: .began)
        model.movePoint(3, freq: 250, gain: -3, phase: .ended)
        XCTAssertEqual(soundFilters("bt.AA-BB")?[3].gain, -3)
    }

    func testCancelledGestureWithoutEndDoesNotBlockTheNext() {
        let model = makeModel()
        model.movePoint(0, freq: 40, gain: 1, phase: .began)
        outputs.routeChanged(to: .airPods)
        // The cancelled drag's .ended never arrives; a new gesture begins.
        model.movePoint(0, freq: 40, gain: 5, phase: .began)
        XCTAssertEqual(model.soundFilters[0].gain, 5)
        clock.advance(by: PublishThrottle.interval)  // stored when the throttle publishes
        XCTAssertEqual(soundFilters("bt.AA-BB")?[0].gain, 5)
    }

    func testCallStartDoesNotCancelGestureOnSameDevice() {
        let model = makeModel()
        model.selectedFilterIndex = 0
        model.movePoint(0, freq: 40, gain: 1, phase: .began)
        var call = OutputInfo.speaker
        call.isCallRoute = true
        outputs.routeChanged(to: call)
        model.movePoint(0, freq: 40, gain: 4, phase: .ended)
        XCTAssertEqual(soundFilters("speaker")?[0].gain, 4)
        XCTAssertEqual(model.selectedFilterIndex, 0)
    }

    // MARK: - Fix round 1: minor findings

    func testAddPointRefusedWhenLayerFull() {
        let free = (0..<24).map { EQFilter(type: .peak, freq: 100 + Double($0), gain: 0, q: 1) }
        store.users = [Preset(id: "user.full", name: "Full", filters: free)]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.full")
        outputs.output = .airPods
        let model = makeModel()
        let before = store.snapshot

        model.addPoint(at: 5000, gain: 0)

        XCTAssertEqual(model.status?.message, "A layer holds at most 24 filters.")
        XCTAssertEqual(store.snapshot, before)
    }

    func testCorrectionRefusedByStoreAlerts() {
        store.profiles["bt.AA-BB"] = .init(correction: Correction(filters: peaks(2)))
        store.refusesCorrections = true
        outputs.output = .airPods
        let model = makeModel()
        publisher.published.removeAll()

        model.applyCorrection(
            ParsedCorrection(preampDb: 0, filters: peaks(3)), source: "S", model: "M")
        XCTAssertEqual(model.status?.message, "The correction has no usable filters.")
        model.status = nil

        model.selectedLayer = .correction
        model.movePoint(0, freq: 300, gain: 1, phase: .ended)
        XCTAssertEqual(model.status?.message, "Couldn't save the change.")
        XCTAssertEqual(store.correction(deviceId: "bt.AA-BB")?.filters.count, 2)
        XCTAssertEqual(publisher.published, [])
    }

    func testEditingUserPresetRefreshesPresetList() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.mine")
        outputs.output = .airPods
        let model = makeModel()

        model.movePoint(0, freq: 100, gain: -7, phase: .ended)

        XCTAssertEqual(model.presets.first { $0.id == "user.mine" }?.filters[0].gain, -7)
    }

    func testSmallerSoundAllowedWhenAlreadyOver() {
        // Hand-edited store: 22 + 4 is already over 24.
        store.users = [
            Preset(id: "user.four", name: "Four", filters: peaks(4)),
            Preset(id: "user.three", name: "Three", filters: peaks(3)),
        ]
        store.profiles["bt.AA-BB"] = .init(
            soundPresetId: "user.four", correction: Correction(filters: peaks(22)))
        outputs.output = .airPods
        let model = makeModel()

        // 22 + 3 is still over, but lower: allowed, so the user can work back down.
        model.selectSound("user.three")

        XCTAssertNil(model.status?.message)
        XCTAssertEqual(soundId("bt.AA-BB"), "user.three")
    }

    func testRefusedDragAlertsOncePerGesture() {
        var sound = peaks(4)
        sound.append(EQFilter(type: .peak, freq: 9000, gain: 0, q: 1))
        store.users = [Preset(id: "user.five", name: "Five", filters: sound)]
        store.profiles["bt.AA-BB"] = .init(
            soundPresetId: "user.five", correction: Correction(filters: peaks(20)))
        outputs.output = .airPods
        let model = makeModel()

        model.movePoint(4, freq: 9000, gain: 2, phase: .began)
        XCTAssertNotNil(model.status?.message)
        model.status = nil
        model.movePoint(4, freq: 9000, gain: 3, phase: .changed)
        XCTAssertNil(model.status?.message, "not presented again mid-drag")
        model.movePoint(4, freq: 9000, gain: 4, phase: .ended)
        XCTAssertNotNil(model.status?.message, "the release says why it did not stick")
    }

    func testSaveEmptySoundExplainsWhy() {
        store.users = [Preset(id: "user.empty", name: "Empty", filters: [])]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.empty")
        outputs.output = .airPods
        let model = makeModel()

        model.saveSoundAs(name: "Nothing")

        XCTAssertEqual(
            model.status?.message, "Add a point to the Sound before saving it as a preset.")
        XCTAssertEqual(store.users.count, 1)
    }

    // MARK: - Fix round 2: Custom presets belong to their device

    func testPresetsHideOtherDevicesCustom() {
        store.users = [
            Preset(id: "user.custom.speaker", name: "Custom", filters: peaks(2)),
            Preset(id: "user.custom.bt.AA-BB", name: "Custom", filters: peaks(3)),
            Preset(id: "user.mine", name: "Mine", filters: peaks(1)),
        ]
        outputs.output = .airPods
        let model = makeModel()

        XCTAssertEqual(
            model.presets.map(\.id),
            ["builtin.flat", "builtin.bass-boost", "user.custom.bt.AA-BB", "user.mine"])

        outputs.routeChanged(to: .speaker)
        XCTAssertEqual(
            model.presets.map(\.id),
            ["builtin.flat", "builtin.bass-boost", "user.custom.speaker", "user.mine"])
    }

    func testEditingAnotherDevicesCustomForksIt() {
        // An old store left the AirPods pointing at the speaker's Custom preset.
        let speakerCustom = Preset(id: "user.custom.speaker", name: "Custom", filters: peaks(3))
        store.users = [speakerCustom]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.custom.speaker")
        outputs.output = .airPods
        let model = makeModel()

        model.movePoint(0, freq: 100, gain: -5, phase: .ended)

        XCTAssertEqual(store.users.first { $0.id == "user.custom.speaker" }, speakerCustom)
        XCTAssertEqual(soundId("bt.AA-BB"), "user.custom.bt.AA-BB")
        let forked = store.users.first { $0.id == "user.custom.bt.AA-BB" }
        XCTAssertEqual(forked?.name, "Custom")
        XCTAssertEqual(forked?.filters.count, 3)
        XCTAssertEqual(forked?.filters[0].gain, -5)
        XCTAssertEqual(model.soundPresetId, "user.custom.bt.AA-BB")
    }

    func testNamedUserPresetEditIsShared() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.mine")
        outputs.output = .airPods
        let model = makeModel()

        model.movePoint(0, freq: 100, gain: 8, phase: .ended)

        XCTAssertEqual(soundId("bt.AA-BB"), "user.mine")
        XCTAssertEqual(soundFilters("speaker")?[0].gain, 8, "a named preset changes everywhere")
    }

    // MARK: - Task 5: the current Sound's name

    func testSoundPresetNameComesFromTheProfile() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(1))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        XCTAssertEqual(model.soundPresetName, "Mine")

        model.renamePreset("user.mine", to: "Late night")
        XCTAssertEqual(model.soundPresetName, "Late night")

        model.selectSound("builtin.bass-boost")
        XCTAssertEqual(model.soundPresetName, "Bass Boost")
    }

    func testSoundPresetNameOfAPresetHiddenFromTheList() {
        // An old store: the AirPods point at the speaker's (renamed) Custom preset.
        store.users = [Preset(id: "user.custom.speaker", name: "Desk", filters: peaks(2))]
        store.profiles["bt.AA-BB"] = .init(soundPresetId: "user.custom.speaker")
        outputs.output = .airPods
        let model = makeModel()

        XCTAssertFalse(model.presets.contains { $0.id == "user.custom.speaker" })
        XCTAssertEqual(model.soundPresetName, "Desk")
    }

    func testSoundPresetNameOfAMissingPreset() {
        store.profiles["speaker"] = .init(soundPresetId: "user.custom.gone")
        XCTAssertEqual(makeModel().soundPresetName, "Custom")
        store.profiles["speaker"] = .init(soundPresetId: "user.gone")
        XCTAssertEqual(makeModel().soundPresetName, "Missing preset")
    }

    func testSelectedLayerFiltersAndBudgetTotal() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["speaker"] = .init(
            soundPresetId: "user.mine",
            correction: Correction(source: "AutoEq", filters: peaks(3) + peaks(1, gain: 0)))
        let model = makeModel()

        XCTAssertEqual(model.selectedLayerFilters, peaks(2))
        XCTAssertNil(model.selectedFilter)
        model.selectedFilterIndex = 1
        XCTAssertEqual(model.selectedFilter, peaks(2)[1])

        model.selectedLayer = .correction
        XCTAssertEqual(model.selectedLayerFilters.count, 4)
        XCTAssertEqual(model.budgetTotal, 5, "a 0 dB peak is free")
    }

    // MARK: - Fix round 1: the non-modal status line

    func testStatusKindSeparatesRefusalsFromFailures() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(20)))
        let model = makeModel()
        XCTAssertNil(model.status)

        model.selectSound("builtin.bass-boost")  // 20 + 4 boosted bands... still fits
        model.addPoint(at: 5000, gain: 6)
        XCTAssertEqual(model.status?.message, "Correction (20) + Sound (5) is more than 24 filters")
        XCTAssertEqual(model.status?.isFailure, false)

        publisher.result = false
        model.selectSound("builtin.flat")
        XCTAssertEqual(model.status?.isFailure, true)
    }

    func testSuccessfulActionClearsTheStatus() {
        store.profiles["speaker"] = .init(correction: Correction(filters: peaks(22)))
        let model = makeModel()
        model.selectSound("builtin.bass-boost")
        XCTAssertNotNil(model.status?.message, "22 + 4 is refused")

        model.selectSound("builtin.flat")
        XCTAssertNil(model.status?.message, "the next successful action clears it")
    }

    func testLiveGestureKeepsTheStatusUntilItEnds() {
        publisher.result = false
        let model = makeModel()
        model.addPoint(at: 1000, gain: 3)
        XCTAssertEqual(model.status?.isFailure, true)

        publisher.result = true
        model.movePoint(0, freq: 1000, gain: 4, phase: .began)
        clock.advance(by: 0.001)
        model.movePoint(0, freq: 1000, gain: 5, phase: .changed)
        XCTAssertEqual(model.status?.isFailure, true, "no flicker while the finger is down")
        model.movePoint(0, freq: 1000, gain: 6, phase: .ended)
        XCTAssertNil(model.status?.message)
    }

    func testSaveSoundAsReportsWhetherItSaved() {
        store.users = [Preset(id: "user.mine", name: "Mine", filters: peaks(2))]
        store.profiles["speaker"] = .init(soundPresetId: "user.mine")
        let model = makeModel()
        XCTAssertFalse(model.saveSoundAs(name: "  "))
        XCTAssertEqual(model.status?.message, "Enter a name for the preset.")
        XCTAssertTrue(model.saveSoundAs(name: "Copy"))
        XCTAssertNil(model.status?.message)
    }
}
