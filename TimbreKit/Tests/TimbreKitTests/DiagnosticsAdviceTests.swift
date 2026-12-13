import GEQCore
import XCTest

@testable import TimbreKit

final class DiagnosticsAdviceTests: XCTestCase {
    private func status(
        active: Bool = true, mixers: Int = 0, outputs: Int = 0, tokensOk: Bool = true,
        listening: Bool = true, age: geq_age = GEQ_AGE_UNDER_1S, generation: UInt16 = 0
    ) -> geq_status {
        var s = geq_status()
        s.loaded = 1
        s.active = active ? 1 : 0
        s.mixer_streams = Int32(mixers)
        s.output_streams = Int32(outputs)
        s.tokens_ok = tokensOk ? 1 : 0
        s.listening = listening ? 1 : 0
        s.last_render = age
        s.generation = generation
        return s
    }

    private func cpu(_ process: UInt32, _ timbre: UInt32) -> geq_cpu_report {
        geq_cpu_report(process_cpu_ms: process, timbre_cpu_ms: timbre)
    }

    private func texts(_ lines: [AdviceLine]) -> [String] { lines.map(\.text) }

    // MARK: - The brief's cases

    func testNoDaemonAnswered() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: nil, cpu: nil),
                DaemonReport(name: "mediaserverd", status: nil, cpu: nil),
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(
            lines,
            [
                AdviceLine(
                    symbol: .warn, text: "No audio daemon answered: reinstall Timbre or respring")
            ])
    }

    func testNoReportsAtAllIsNoDaemonAnswered() {
        let lines = DiagnosticsAdvice.lines(reports: [], previous: nil, elapsed: nil)
        XCTAssertEqual(lines.map(\.symbol), [.warn])
        XCTAssertEqual(lines.first?.text, DiagnosticsAdvice.noDaemon)
    }

    func testProcessingMixers() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 2), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(
            lines.first, AdviceLine(symbol: .ok, text: "audiomxd is processing through 2 mixers ✓"))
    }

    func testInactiveBecauseProfileOff() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(active: false), cpu: nil)],
            previous: nil, elapsed: nil,
            context: DiagnosticsContext(outputOn: false, outputName: "AirPods"))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: the EQ for AirPods is off"))
    }

    func testCpuShareLine() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(7000, 70))
            ],
            previous: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(1000, 10))
            ], elapsed: 60)
        XCTAssertTrue(
            texts(lines).contains(
                "Timbre used 0.1 % of one core since the last check (audiomxd total 10.0 %)"),
            "\(texts(lines))")
        XCTAssertEqual(lines.last, AdviceLine(symbol: .info, text: DiagnosticsAdvice.upperBound))
    }

    func testRestartDetected() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(500, 5))],
            previous: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(9000, 90))
            ], elapsed: 60)
        XCTAssertTrue(
            texts(lines).contains("audiomxd restarted since the last check"), "\(texts(lines))")
        XCTAssertFalse(texts(lines).contains { $0.contains("since the last check (") })
    }

    func testFirstCheckShowsTotalsOnly() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 2), cpu: cpu(12300, 400))
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(
            texts(lines),
            [
                "audiomxd is processing through 2 mixers ✓",
                "audiomxd has used 12.3 s of CPU since it started, Timbre 0.4 s of it",
                DiagnosticsAdvice.upperBound,
            ])
        XCTAssertFalse(texts(lines).contains { $0.contains("since the last check") })
    }

    // MARK: - More states

    func testUpperBoundSaysWallTime() {
        XCTAssertEqual(
            DiagnosticsAdvice.upperBound, "Timbre's figure is an upper bound (wall time).")
    }

    func testOneMixerAndOutputStages() {
        let one = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(one.first?.text, "audiomxd is processing through 1 mixer ✓")
        let both = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 2, outputs: 1), cpu: nil)
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(
            both.first?.text, "audiomxd is processing through 2 mixers and 1 output stage ✓")
        let outputs = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(outputs: 3), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(outputs.first?.text, "audiomxd is processing through 3 output stages ✓")
    }

    func testProcessingWithoutKnownStreams() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(lines.first, AdviceLine(symbol: .ok, text: "audiomxd is processing ✓"))
    }

    // MARK: - Fix round 1: the daemon's report is the truth

    private let stillProcessing =
        "audiomxd is still processing the previous settings; your last change wasn't applied"
    private let ready = "audiomxd is ready; play something to check it's processing"

    func testEachAgeBucket() {
        let expected: [(geq_age, AdviceLine)] = [
            (
                GEQ_AGE_UNDER_1S,
                AdviceLine(symbol: .ok, text: "audiomxd is processing through 2 mixers ✓")
            ),
            (
                GEQ_AGE_UNDER_10S,
                AdviceLine(symbol: .ok, text: "audiomxd is processing through 2 mixers ✓")
            ),
            (GEQ_AGE_UNDER_60S, AdviceLine(symbol: .info, text: ready)),
            (GEQ_AGE_OLDER, AdviceLine(symbol: .info, text: ready)),
            (GEQ_AGE_NEVER, AdviceLine(symbol: .info, text: ready)),
        ]
        for (age, line) in expected {
            let lines = DiagnosticsAdvice.lines(
                reports: [
                    DaemonReport(name: "audiomxd", status: status(mixers: 2, age: age), cpu: nil)
                ],
                previous: nil, elapsed: nil)
            XCTAssertEqual(lines.first, line, "age bucket \(age.rawValue)")
        }
    }

    func testStoreOffButDaemonStillProcessing() {
        // A failed publish: the switch is stored off, the daemon still equalizes.
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 2), cpu: nil)],
            previous: nil, elapsed: nil, context: DiagnosticsContext(outputOn: false))
        XCTAssertEqual(lines.first, AdviceLine(symbol: .warn, text: stillProcessing))
    }

    func testStoreOffAndDaemonIdleSaysOff() {
        // Selected with an off config: active, but nothing equalized recently.
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(
                    name: "audiomxd", status: status(mixers: 2, age: GEQ_AGE_OLDER), cpu: nil)
            ], previous: nil, elapsed: nil,
            context: DiagnosticsContext(outputOn: false, outputName: "AirPods"))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: the EQ for AirPods is off"))
    }

    func testMasterSwitchOffIsNamed() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(active: false), cpu: nil)],
            previous: nil, elapsed: nil,
            context: DiagnosticsContext(masterOn: false, outputOn: true, outputName: "AirPods"))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: the master switch is off"))
    }

    // MARK: - Fix round 2: the published generation decides "applied"

    private func line(
        daemon: UInt16, wire: UInt16?, age: geq_age = GEQ_AGE_UNDER_1S, masterOn: Bool = true,
        outputOn: Bool = true, wireOn: Bool? = nil
    ) -> AdviceLine? {
        DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(
                    name: "audiomxd", status: status(mixers: 2, age: age, generation: daemon),
                    cpu: nil)
            ], previous: nil, elapsed: nil,
            context: DiagnosticsContext(
                masterOn: masterOn, outputOn: outputOn, outputName: "AirPods",
                // The published header agrees with the store unless a test says otherwise.
                wireGeneration: wire,
                wireEnabled: wire == nil ? nil : (wireOn ?? (masterOn && outputOn)))
        ).first
    }

    // MARK: - Fix round 3: the published enabled bit against the store

    func testStoredOffButPublishedOnIsNotApplied() {
        // The "off" never reached the wire (e.g. the publish lock timed out).
        XCTAssertEqual(
            line(daemon: 7, wire: 7, outputOn: false, wireOn: true),
            AdviceLine(symbol: .warn, text: stillProcessing))
        XCTAssertEqual(
            line(daemon: 7, wire: 7, age: GEQ_AGE_OLDER, masterOn: false, wireOn: true),
            AdviceLine(symbol: .warn, text: stillProcessing))
    }

    func testStoredOnButPublishedOffIsNotApplied() {
        XCTAssertEqual(
            line(daemon: 7, wire: 7, wireOn: false),
            AdviceLine(symbol: .warn, text: stillProcessing))
    }

    func testGenerationBehindIsNotApplied() {
        XCTAssertEqual(line(daemon: 6, wire: 7), AdviceLine(symbol: .warn, text: stillProcessing))
        XCTAssertEqual(
            line(daemon: 6, wire: 7, age: GEQ_AGE_OLDER, outputOn: false),
            AdviceLine(symbol: .warn, text: stillProcessing), "whatever last_render says")
    }

    func testGenerationAppliedAndOffNamesTheSwitch() {
        // Right after a successful "off": the fade-out still counts as recent.
        XCTAssertEqual(
            line(daemon: 7, wire: 7, outputOn: false),
            AdviceLine(
                symbol: .info,
                text: "audiomxd answered but isn't processing: the EQ for AirPods is off"))
        XCTAssertEqual(
            line(daemon: 7, wire: 7, age: GEQ_AGE_UNDER_10S, masterOn: false),
            AdviceLine(
                symbol: .info,
                text: "audiomxd answered but isn't processing: the master switch is off"))
    }

    func testGenerationAppliedAndOnUsesTheAge() {
        XCTAssertEqual(
            line(daemon: 7, wire: 7),
            AdviceLine(symbol: .ok, text: "audiomxd is processing through 2 mixers ✓"))
        XCTAssertEqual(
            line(daemon: 7, wire: 7, age: GEQ_AGE_OLDER), AdviceLine(symbol: .info, text: ready))
    }

    func testWrappedGeneration() {
        XCTAssertEqual(
            line(daemon: 65535, wire: 0), AdviceLine(symbol: .warn, text: stillProcessing))
        XCTAssertEqual(line(daemon: 65535, wire: 65535, outputOn: false)?.symbol, .info)
    }

    func testUnreadableHeaderFallsBackToTheAge() {
        XCTAssertEqual(
            line(daemon: 3, wire: nil, outputOn: false),
            AdviceLine(symbol: .warn, text: stillProcessing))
        XCTAssertEqual(line(daemon: 3, wire: nil)?.symbol, .ok)
    }

    func testInactiveDaemonIgnoresTheGeneration() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(
                    name: "audiomxd", status: status(active: false, generation: 1), cpu: nil)
            ], previous: nil, elapsed: nil,
            context: DiagnosticsContext(outputOn: false, outputName: "AirPods", wireGeneration: 9))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: the EQ for AirPods is off"))
    }

    func testMasterOffButDaemonStillProcessing() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: nil)],
            previous: nil, elapsed: nil, context: DiagnosticsContext(masterOn: false))
        XCTAssertEqual(lines.first, AdviceLine(symbol: .warn, text: stillProcessing))
    }

    func testDaemonTurnedOffInAdvanced() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "mediaserverd", status: status(active: false), cpu: nil)],
            previous: nil, elapsed: nil,
            context: DiagnosticsContext(daemonsOff: ["mediaserverd"]))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .info,
                text: "mediaserverd answered but isn't processing: it is off in Advanced"))
    }

    func testSettingsUnreadable() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(
                    name: "audiomxd", status: status(active: false, tokensOk: false), cpu: nil)
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(
            lines.first,
            AdviceLine(symbol: .warn, text: "audiomxd can't read Timbre's settings: respring"))
    }

    func testNotListeningIsUnreadable() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(
                    name: "audiomxd", status: status(mixers: 1, listening: false), cpu: nil)
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(lines.first?.text, "audiomxd can't read Timbre's settings: respring")
    }

    func testNoConfigYet() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(active: false), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: no settings reached it, respring"))
    }

    func testOneDaemonSilentIsInfo() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 2), cpu: nil),
                DaemonReport(name: "mediaserverd", status: nil, cpu: nil),
            ], previous: nil, elapsed: nil)
        XCTAssertEqual(lines.map(\.symbol), [.ok, .info])
        XCTAssertEqual(lines[1].text, "mediaserverd didn't answer")
    }

    func testShortWindowShowsTotals() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(7000, 70))
            ],
            previous: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(1000, 10))
            ], elapsed: 5)
        XCTAssertTrue(texts(lines).contains { $0.hasPrefix("audiomxd has used 7.0 s of CPU") })
        XCTAssertFalse(texts(lines).contains { $0.contains("since the last check") })
    }

    func testDaemonWithoutEarlierSampleShowsTotals() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(7000, 70))
            ],
            previous: [DaemonReport(name: "mediaserverd", status: nil, cpu: cpu(1, 1))],
            elapsed: 60)
        XCTAssertTrue(texts(lines).contains { $0.hasPrefix("audiomxd has used") })
    }

    func testNoCpuNoUpperBound() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertFalse(texts(lines).contains(DiagnosticsAdvice.upperBound))
    }

    func testPercentText() {
        XCTAssertEqual(DiagnosticsAdvice.percentText(0.2), "0.2 %")
        XCTAssertEqual(DiagnosticsAdvice.percentText(0.01), "<0.1 %")
        XCTAssertEqual(DiagnosticsAdvice.percentText(0), "0.0 %")
        XCTAssertEqual(DiagnosticsAdvice.percentText(3.14), "3.1 %")
    }

    // MARK: - Reports from the notify words

    func testReportFromWords() {
        var s = status(mixers: 2)
        let report = DaemonReport(
            name: "audiomxd", statusWord: geq_status_pack(&s),
            cpuWord: {
                var c = cpu(1000, 10)
                return geq_cpu_pack(&c)
            }())
        XCTAssertEqual(report.status?.mixer_streams, 2)
        XCTAssertEqual(report.cpu?.process_cpu_ms, 1000)
        let silent = DaemonReport(name: "audiomxd", statusWord: 0, cpuWord: 0)
        XCTAssertNil(silent.status)
        XCTAssertNil(silent.cpu)
    }

    // MARK: - The baseline between checks

    func testHistoryGivesBaselineAndElapsed() {
        var history = DiagnosticsHistory()
        let one = history.record(
            [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(1000, 10))], at: 100)
        XCTAssertTrue(one.isEmpty)
        let two = history.record(
            [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(7000, 70))], at: 160)
        XCTAssertEqual(two["audiomxd"]?.cpu.process_cpu_ms, 1000)
        XCTAssertEqual(two["audiomxd"]?.elapsed, 60)
    }

    func testHistoryKeepsLastGoodSamplePerDaemon() {
        var history = DiagnosticsHistory()
        _ = history.record(
            [
                DaemonReport(name: "audiomxd", status: status(), cpu: cpu(1000, 10)),
                DaemonReport(name: "mediaserverd", status: status(), cpu: cpu(500, 5)),
            ], at: 100)
        // mediaserverd misses this check; audiomxd answers.
        _ = history.record(
            [
                DaemonReport(name: "audiomxd", status: status(), cpu: cpu(4000, 40)),
                DaemonReport(name: "mediaserverd", status: nil, cpu: nil),
            ], at: 130)
        let third = history.record(
            [
                DaemonReport(name: "audiomxd", status: status(), cpu: cpu(7000, 70)),
                DaemonReport(name: "mediaserverd", status: status(), cpu: cpu(1100, 11)),
            ], at: 160)
        XCTAssertEqual(third["audiomxd"]?.cpu.process_cpu_ms, 4000)
        XCTAssertEqual(third["audiomxd"]?.elapsed, 30)
        XCTAssertEqual(third["mediaserverd"]?.cpu.process_cpu_ms, 500, "its last good sample")
        XCTAssertEqual(third["mediaserverd"]?.elapsed, 60)
    }

    func testPerDaemonBaselinesGiveEachItsShare() {
        let lines = DiagnosticsAdvice.lines(
            reports: [
                DaemonReport(name: "audiomxd", status: status(mixers: 1), cpu: cpu(7000, 70)),
                DaemonReport(name: "mediaserverd", status: status(mixers: 1), cpu: cpu(1100, 11)),
            ],
            baselines: [
                "audiomxd": CpuBaseline(cpu: cpu(4000, 40), elapsed: 30),
                "mediaserverd": CpuBaseline(cpu: cpu(500, 5), elapsed: 60),
            ])
        XCTAssertTrue(
            lines.map(\.text).contains(
                "Timbre used 0.1 % of one core since the last check (audiomxd total 10.0 %)"))
        XCTAssertTrue(
            lines.map(\.text).contains(
                "Timbre used <0.1 % of one core since the last check (mediaserverd total 1.0 %)"))
    }
}
