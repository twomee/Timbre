import Foundation

#if canImport(GEQCore)
    import GEQCore
#endif

/// One line of "Check my setup" advice.
public struct AdviceLine: Equatable {
    public enum Symbol: Equatable {
        case ok
        case warn
        case info
    }

    public var symbol: Symbol
    public var text: String

    public init(symbol: Symbol, text: String) {
        self.symbol = symbol
        self.text = text
    }
}

/// What the app knows that the daemons don't: whether the EQ of the playing
/// output is on (the master switch and the output's own), and which daemons
/// are switched off in Advanced.
public struct DiagnosticsContext: Equatable {
    public var eqOn: Bool
    public var daemonsOff: Set<String>

    public init(eqOn: Bool = true, daemonsOff: Set<String> = []) {
        self.eqOn = eqOn
        self.daemonsOff = daemonsOff
    }
}

/// Turns the daemons' status and CPU words into plain-language advice. Pure.
public enum DiagnosticsAdvice {
    public static let noDaemon = "No audio daemon answered: reinstall Timbre or respring"
    public static let upperBound = "Timbre's figure is an upper bound (wall time)."
    /// The shortest window worth a percentage: the daemons count in whole ms.
    public static let minimumWindow: Double = 10

    /// A status line per daemon, then a CPU line per daemon that sent numbers:
    /// the share of one core since `previous` when it is at least
    /// `minimumWindow` seconds old, a restart when a counter went backwards,
    /// else the totals since the daemon started.
    public static func lines(
        reports: [DaemonReport], previous: [DaemonReport]?, elapsed: Double?,
        context: DiagnosticsContext = DiagnosticsContext()
    ) -> [AdviceLine] {
        guard reports.contains(where: { $0.status != nil }) else {
            return [AdviceLine(symbol: .warn, text: noDaemon)]
        }
        var lines = reports.map { statusLine($0, context: context) }
        var cpuShown = false
        for report in reports {
            guard let after = report.cpu else { continue }
            cpuShown = true
            lines.append(
                cpuLine(
                    report.name, after: after,
                    before: previous?.first { $0.name == report.name }?.cpu, elapsed: elapsed))
        }
        if cpuShown { lines.append(AdviceLine(symbol: .info, text: upperBound)) }
        return lines
    }

    private static func statusLine(_ report: DaemonReport, context: DiagnosticsContext)
        -> AdviceLine
    {
        let name = report.name
        guard let status = report.status else {
            return AdviceLine(symbol: .info, text: "\(name) didn't answer")
        }
        let notProcessing = "\(name) answered but isn't processing"
        if context.daemonsOff.contains(name) {
            return AdviceLine(symbol: .info, text: "\(notProcessing): it is off in Advanced")
        }
        if status.tokens_ok == 0 || status.listening == 0 {
            return AdviceLine(symbol: .warn, text: "\(name) can't read Timbre's settings: respring")
        }
        // `active` means selected with a config applied; that config may be off.
        if !context.eqOn {
            return AdviceLine(
                symbol: .warn, text: "\(notProcessing): the EQ for this output is off")
        }
        if status.active == 0 {
            return AdviceLine(
                symbol: .warn, text: "\(notProcessing): no settings reached it, respring")
        }
        guard let stages = stagesText(status) else {
            return AdviceLine(
                symbol: .info, text: "\(name) is ready: play something, then check again")
        }
        return AdviceLine(symbol: .ok, text: "\(name) is processing through \(stages) ✓")
    }

    /// "2 mixers", "1 output stage", "2 mixers and 1 output stage"; nil for none.
    private static func stagesText(_ status: geq_status) -> String? {
        func count(_ n: Int32, _ noun: String) -> String? {
            n > 0 ? "\(n) \(noun)\(n == 1 ? "" : "s")" : nil
        }
        let parts = [
            count(status.mixer_streams, "mixer"), count(status.output_streams, "output stage"),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    private static func cpuLine(
        _ name: String, after: geq_cpu_report, before: geq_cpu_report?, elapsed: Double?
    ) -> AdviceLine {
        if var before, let elapsed, elapsed >= minimumWindow {
            var after = after
            var processPercent = -1.0
            let timbrePercent = geq_cpu_share_percent(&before, &after, elapsed, &processPercent)
            if timbrePercent < 0 {
                return AdviceLine(symbol: .info, text: "\(name) restarted since the last check")
            }
            return AdviceLine(
                symbol: .info,
                text: "Timbre used \(percentText(timbrePercent)) of one core since the last check "
                    + "(\(name) total \(percentText(processPercent)))")
        }
        return AdviceLine(
            symbol: .info,
            text: "\(name) has used \(secondsText(after.process_cpu_ms)) of CPU since it started, "
                + "Timbre \(secondsText(after.timbre_cpu_ms)) of it")
    }

    /// "3.1 %"; a share too small to show at one decimal is "<0.1 %".
    static func percentText(_ percent: Double) -> String {
        if percent > 0, percent < 0.05 { return "<0.1 %" }
        return String(format: "%.1f %%", percent)
    }

    /// 12345 ms -> "12.3 s".
    static func secondsText(_ ms: UInt32) -> String {
        String(format: "%.1f s", Double(ms) / 1000)
    }
}
