import GEQCore
import XCTest

@testable import TimbreKit

final class DiagnosticsAdviceTests: XCTestCase {
    private func status(
        active: Bool = true, mixers: Int = 0, outputs: Int = 0, tokensOk: Bool = true,
        listening: Bool = true
    ) -> geq_status {
        var s = geq_status()
        s.loaded = 1
        s.active = active ? 1 : 0
        s.mixer_streams = Int32(mixers)
        s.output_streams = Int32(outputs)
        s.tokens_ok = tokensOk ? 1 : 0
        s.listening = listening ? 1 : 0
        s.last_render = GEQ_AGE_UNDER_1S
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
            previous: nil, elapsed: nil, context: DiagnosticsContext(eqOn: false))
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .warn,
                text: "audiomxd answered but isn't processing: the EQ for this output is off"))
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

    func testReadyWithoutStreams() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(), cpu: nil)],
            previous: nil, elapsed: nil)
        XCTAssertEqual(
            lines.first,
            AdviceLine(
                symbol: .info, text: "audiomxd is ready: play something, then check again"))
    }

    func testActiveButEqOffIsNotProcessing() {
        // `active` means selected with a config; the config itself may be off.
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "audiomxd", status: status(mixers: 2), cpu: nil)],
            previous: nil, elapsed: nil, context: DiagnosticsContext(eqOn: false))
        XCTAssertEqual(lines.first?.symbol, .warn)
        XCTAssertEqual(
            lines.first?.text,
            "audiomxd answered but isn't processing: the EQ for this output is off")
    }

    func testDaemonTurnedOffInAdvanced() {
        let lines = DiagnosticsAdvice.lines(
            reports: [DaemonReport(name: "mediaserverd", status: status(active: false), cpu: nil)],
            previous: nil, elapsed: nil,
            context: DiagnosticsContext(eqOn: true, daemonsOff: ["mediaserverd"]))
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

    func testHistoryGivesPreviousAndElapsed() {
        var history = DiagnosticsHistory()
        let first = [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(1000, 10))]
        let one = history.record(first, at: 100)
        XCTAssertNil(one.previous)
        XCTAssertNil(one.elapsed)

        let second = [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(7000, 70))]
        let two = history.record(second, at: 160)
        XCTAssertEqual(two.previous?.first?.cpu?.process_cpu_ms, 1000)
        XCTAssertEqual(two.elapsed, 60)
    }

    func testHistoryKeepsLastGoodBaseline() {
        var history = DiagnosticsHistory()
        _ = history.record(
            [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(1000, 10))], at: 100)
        // A check where nothing answered does not replace the baseline.
        _ = history.record([DaemonReport(name: "audiomxd", status: nil, cpu: nil)], at: 130)
        let third = history.record(
            [DaemonReport(name: "audiomxd", status: status(), cpu: cpu(7000, 70))], at: 160)
        XCTAssertEqual(third.previous?.first?.cpu?.process_cpu_ms, 1000)
        XCTAssertEqual(third.elapsed, 60)
    }
}
