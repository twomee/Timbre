import Foundation

/// The answer of one "Check my setup" round trip.
public enum StatusCheckResult {
    /// Another check (the Settings pane's or another app instance's) was in
    /// flight: nothing was asked, so its replies were left alone.
    case busy
    /// One report per daemon, read at `time` (seconds on a clock that keeps
    /// running while the device sleeps), and the generation of the config
    /// last published and its enabled bit (nil: the wire header could not be read).
    case reports(
        [DaemonReport], time: TimeInterval, wireGeneration: UInt16? = nil,
        wireEnabled: Bool? = nil)
}

/// Asks the audio daemons for their status. The live one is `StatusClient`.
public protocol StatusChecking: AnyObject {
    /// Never blocks the caller's thread.
    func check() async -> StatusCheckResult
}

/// The state of the "Check my setup" screen: runs a check and turns the
/// answers into advice, keeping the baseline for the CPU share between checks.
@MainActor
public final class CheckSetupModel: ObservableObject {
    public static let busyText = "Another check is running"

    public enum State: Equatable {
        case idle
        case running
        case busy
        case done([AdviceLine])
    }

    @Published public private(set) var state: State = .idle
    public var isRunning: Bool { state == .running }

    private let client: StatusChecking
    private var history = DiagnosticsHistory()

    public init(client: StatusChecking) {
        self.client = client
    }

    /// One check. Ignored while one is already running here; another
    /// process's check shows `busyText`.
    public func run(context: DiagnosticsContext) async {
        guard !isRunning else { return }
        state = .running
        switch await client.check() {
        case .busy:
            state = .busy
        case .reports(let reports, let time, let wireGeneration, let wireEnabled):
            var context = context
            context.wireGeneration = wireGeneration
            context.wireEnabled = wireEnabled
            let baselines = history.record(reports, at: time)
            state = .done(
                DiagnosticsAdvice.lines(reports: reports, baselines: baselines, context: context))
        }
    }
}
