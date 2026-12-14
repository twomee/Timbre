import XCTest

@testable import TimbreKit

/// The Settings and Outputs screens' part of AppModel: the global keys, the
/// new-device default and the remembered outputs.
@MainActor
final class AppModelSettingsTests: XCTestCase {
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

    // MARK: - Globals

    func testGlobalsReadFromTheStore() {
        store.global.autoPreamp = false
        store.global.preamp = -3
        store.global.target = .mixer
        let model = makeModel()
        XCTAssertEqual(model.globals.autoPreamp, false)
        XCTAssertEqual(model.globals.preamp, -3)
        XCTAssertEqual(model.globals.target, .mixer)
        XCTAssertEqual(model.globals, store.globals())
    }

    func testEveryGlobalSetterStoresAndPublishes() {
        let model = makeModel()
        let steps: [(String, () -> Void)] = [
            ("autoPreamp", { model.setAutoPreamp(false) }),
            ("preamp", { model.setPreamp(-4.2, phase: .ended) }),
            ("target", { model.setTarget(.output) }),
            ("audiomxd", { model.setDaemon(.audiomxd, on: false) }),
            ("mediaserverd", { model.setDaemon(.mediaserverd, on: false) }),
            ("verbose", { model.setVerbose(true) }),
        ]
        for (name, step) in steps {
            publisher.published.removeAll()
            step()
            XCTAssertEqual(publisher.published, [.airPods], "\(name) publishes")
        }
        XCTAssertEqual(
            store.global,
            GlobalSettings(
                enabled: true, autoPreamp: false, preamp: -4.2, target: .output,
                audiomxd: false, mediaserverd: false, verbose: true))
        XCTAssertEqual(model.globals, store.global)
        XCTAssertNil(model.status)
    }

    /// The master switch (Settings): saved, then published once; a refused
    /// write goes to the status line.
    func testMasterSwitchSavesThenPublishes() {
        let model = makeModel()
        var enabledAtPublish: [Bool] = []
        publisher.onPublish = { [unowned self] _ in enabledAtPublish.append(store.global.enabled) }
        model.setMasterEnabled(false)
        XCTAssertFalse(store.global.enabled)
        XCTAssertFalse(model.globals.enabled)
        XCTAssertEqual(enabledAtPublish, [false])
        model.setMasterEnabled(true)
        XCTAssertTrue(model.globals.enabled)
        XCTAssertEqual(enabledAtPublish, [false, true])
        XCTAssertNil(model.status)
    }

    func testMasterSwitchRefusedWriteGoesToTheStatusLine() {
        store.refusesMasterWrites = true
        let model = makeModel()
        model.setMasterEnabled(false)
        XCTAssertTrue(model.globals.enabled, "shows what is stored")
        XCTAssertEqual(model.status, .failure(AppModel.Message.saveFailed))
        XCTAssertTrue(publisher.published.isEmpty, "nothing changed, so nothing is published")
    }

    func testPreampIsClampedAndRoundedToSteps() {
        let model = makeModel()
        model.setPreamp(-30, phase: .ended)
        XCTAssertEqual(model.globals.preamp, -24)
        model.setPreamp(9, phase: .ended)
        XCTAssertEqual(model.globals.preamp, 6)
        model.setPreamp(-1.26, phase: .ended)
        XCTAssertEqual(model.globals.preamp, -1.3, accuracy: 1e-9)
        model.setPreamp(.nan, phase: .ended)
        XCTAssertEqual(model.globals.preamp, -1.3, accuracy: 1e-9, "a non-number is ignored")
    }

    func testPreampDragIsThrottledAndEndsOnTheReleasedValue() {
        let model = makeModel()
        var publishedPreamps: [Double] = []
        publisher.onPublish = { [unowned self] _ in
            publishedPreamps.append(self.store.global.preamp)
        }
        for step in 1...10 {
            model.setPreamp(-Double(step), phase: .changed)
            clock.advance(by: 0.010)
        }
        model.setPreamp(-11, phase: .ended)
        clock.advance(by: 1)
        XCTAssertLessThanOrEqual(publishedPreamps.count, 5)
        XCTAssertEqual(publishedPreamps.last, -11)
    }

    func testDiagnosticsContext() {
        let model = makeModel()
        XCTAssertEqual(
            model.diagnosticsContext, DiagnosticsContext(outputName: "AirPods", daemonsOff: []))
        model.setDaemon(.mediaserverd, on: false)
        model.toggleEnabled()
        XCTAssertEqual(
            model.diagnosticsContext,
            DiagnosticsContext(outputOn: false, outputName: "AirPods", daemonsOff: ["mediaserverd"])
        )
        model.toggleEnabled()
        store.global.enabled = false
        model.reload()
        XCTAssertFalse(model.diagnosticsContext.masterOn, "the master switch is told apart")
        XCTAssertTrue(model.diagnosticsContext.outputOn)
    }

    func testTargetTitles() {
        XCTAssertEqual(ProcessingTarget.allCases.map(\.title), ["Auto", "Mixer", "Output", "All"])
    }

    // MARK: - Remembered outputs

    private let sony = RememberedOutput(
        deviceId: "bt.SONY", kind: .bluetooth, displayName: "WH-1000XM5",
        lastSeen: Date(timeIntervalSince1970: 100))
    private let airPodsSeen = RememberedOutput(
        deviceId: "bt.AA-BB", kind: .bluetooth, displayName: "AirPods",
        lastSeen: Date(timeIntervalSince1970: 200))

    func testRememberedLeavesOutTheConnectedOutput() {
        store.seen = [airPodsSeen, sony]
        store.profiles["bt.SONY"] = .init(
            enabled: false, soundPresetId: "builtin.bass-boost",
            correction: Correction(
                source: "AutoEq", filters: [EQFilter(type: .peak, freq: 100, gain: 2, q: 1)]))
        let model = makeModel()
        XCTAssertEqual(model.remembered.map(\.id), ["bt.SONY"])
        let state = model.remembered[0]
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.soundPresetName, "Bass Boost")
        XCTAssertEqual(state.correction?.source, "AutoEq")
    }

    func testRememberedSwitchStoresThatDevice() {
        store.seen = [sony]
        let model = makeModel()
        XCTAssertTrue(model.remembered[0].enabled, "a new Bluetooth device starts on")
        publisher.published.removeAll()
        model.setRememberedEnabled(false, deviceId: "bt.SONY")
        XCTAssertEqual(store.profiles["bt.SONY"]?.enabled, false)
        XCTAssertFalse(model.remembered[0].enabled)
        XCTAssertTrue(model.enabled, "the connected output is untouched")
        XCTAssertEqual(publisher.published.count, 1)
    }

    func testRememberedSwitchForUnknownDeviceDoesNothing() {
        let model = makeModel()
        model.setRememberedEnabled(false, deviceId: "bt.NOPE")
        XCTAssertNil(store.profiles["bt.NOPE"])
        XCTAssertTrue(publisher.published.isEmpty)
    }

    func testForgetRemovesFromRemembered() {
        store.seen = [sony]
        let model = makeModel()
        model.forget(deviceId: "bt.SONY")
        XCTAssertTrue(model.remembered.isEmpty)
    }

    func testLayersSummary() {
        XCTAssertEqual(EQText.layersSummary(correction: nil, soundName: "Flat"), "Sound: Flat")
        XCTAssertEqual(
            EQText.layersSummary(
                correction: Correction(source: "AutoEq", filters: []), soundName: "Vocal"),
            "Correction: AutoEq · Sound: Vocal")
    }

    func testBlankRememberedNameIsGeneric() {
        store.seen = [
            RememberedOutput(deviceId: "usb.X", kind: .usb, displayName: " ", lastSeen: Date())
        ]
        let model = makeModel()
        XCTAssertEqual(model.remembered.first?.output.displayName, "USB Audio")
    }

    func testGenericNames() {
        XCTAssertEqual(
            [OutputKind.speaker, .bluetooth, .wired, .usb, .other].map(\.genericName),
            ["iPhone Speaker", "Bluetooth", "Headphones", "USB Audio", "Other"])
    }
}
