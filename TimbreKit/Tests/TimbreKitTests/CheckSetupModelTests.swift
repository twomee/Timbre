import GEQCore
import XCTest

@testable import TimbreKit

final class FakeStatusClient: StatusChecking {
    var results: [StatusCheckResult] = []
    private(set) var calls = 0
    /// Set to hold the next check open until `release()`.
    var gate: CheckedContinuation<Void, Never>?
    var holds = false

    func check() async -> StatusCheckResult {
        calls += 1
        if holds { await withCheckedContinuation { gate = $0 } }
        return results.isEmpty ? .busy : results.removeFirst()
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}

@MainActor
final class CheckSetupModelTests: XCTestCase {
    private func report(_ cpu: (UInt32, UInt32)?) -> DaemonReport {
        var s = geq_status()
        s.loaded = 1
        s.active = 1
        s.mixer_streams = 2
        s.tokens_ok = 1
        s.listening = 1
        s.last_render = GEQ_AGE_UNDER_1S
        return DaemonReport(
            name: "audiomxd", status: s,
            cpu: cpu.map { geq_cpu_report(process_cpu_ms: $0.0, timbre_cpu_ms: $0.1) })
    }

    func testNoDaemonAnswered() async {
        let client = FakeStatusClient()
        client.results = [
            .reports([DaemonReport(name: "audiomxd", status: nil, cpu: nil)], time: 1)
        ]
        let model = CheckSetupModel(client: client)
        XCTAssertEqual(model.state, .idle)
        await model.run(context: DiagnosticsContext())
        XCTAssertEqual(
            model.state, .done([AdviceLine(symbol: .warn, text: DiagnosticsAdvice.noDaemon)]))
    }

    func testBusySaysAnotherCheckIsRunning() async {
        let client = FakeStatusClient()
        client.results = [.busy]
        let model = CheckSetupModel(client: client)
        await model.run(context: DiagnosticsContext())
        XCTAssertEqual(model.state, .busy)
        XCTAssertEqual(CheckSetupModel.busyText, "Another check is running")
    }

    func testSecondCheckComparesWithTheFirst() async {
        let client = FakeStatusClient()
        client.results = [
            .reports([report((1000, 10))], time: 100), .reports([report((7000, 70))], time: 160),
        ]
        let model = CheckSetupModel(client: client)
        await model.run(context: DiagnosticsContext())
        await model.run(context: DiagnosticsContext())
        guard case .done(let lines) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertTrue(
            lines.map(\.text).contains(
                "Timbre used 0.1 % of one core since the last check (audiomxd total 10.0 %)"))
    }

    func testContextIsUsed() async {
        let client = FakeStatusClient()
        client.results = [.reports([report(nil)], time: 1)]
        let model = CheckSetupModel(client: client)
        await model.run(context: DiagnosticsContext(outputOn: false))
        guard case .done(let lines) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(lines.first?.symbol, .warn, "stored off while the daemon processes")
    }

    func testWireGenerationReachesTheAdvice() async {
        let client = FakeStatusClient()
        client.results = [
            .reports([report(nil)], time: 1, wireGeneration: 0, wireEnabled: false),
            .reports([report(nil)], time: 2, wireGeneration: 5, wireEnabled: true),
        ]
        let model = CheckSetupModel(client: client)
        await model.run(context: DiagnosticsContext())
        guard case .done(let first) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(first.first?.symbol, .warn, "stored on, published off")
        await model.run(context: DiagnosticsContext())
        guard case .done(let lines) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(lines.first?.symbol, .warn, "the daemon applied 0, 5 was published")
    }

    func testRunWhileRunningIsIgnored() async {
        let client = FakeStatusClient()
        client.holds = true
        client.results = [.reports([report(nil)], time: 1)]
        let model = CheckSetupModel(client: client)
        let first = Task { await model.run(context: DiagnosticsContext()) }
        while client.gate == nil { await Task.yield() }
        XCTAssertEqual(model.state, .running)
        XCTAssertTrue(model.isRunning)
        await model.run(context: DiagnosticsContext())
        XCTAssertEqual(client.calls, 1, "one check at a time in the app too")
        client.release()
        await first.value
        XCTAssertFalse(model.isRunning)
    }
}
