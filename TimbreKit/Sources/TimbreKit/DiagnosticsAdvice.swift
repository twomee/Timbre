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

/// What the app has stored, which explains (never overrides) what a daemon
/// reports: the master switch, the playing output's own switch and name, and
/// the daemons switched off in Advanced.
public struct DiagnosticsContext: Equatable {
    public var masterOn: Bool
    public var outputOn: Bool
    public var outputName: String
    public var daemonsOff: Set<String>
    /// The generation of the config last published (the wire header), read
    /// by the check; nil when it could not be read.
    public var wireGeneration: UInt16?
    /// The enabled bit of that published config (master && the output's
    /// profile); nil with `wireGeneration`.
    public var wireEnabled: Bool?

    public init(
        masterOn: Bool = true, outputOn: Bool = true, outputName: String = "this output",
        daemonsOff: Set<String> = [], wireGeneration: UInt16? = nil, wireEnabled: Bool? = nil
    ) {
        self.masterOn = masterOn
        self.outputOn = outputOn
        self.outputName = outputName
        self.daemonsOff = daemonsOff
        self.wireGeneration = wireGeneration
        self.wireEnabled = wireEnabled
    }

    var eqOn: Bool { masterOn && outputOn }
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
        var baselines: [String: CpuBaseline] = [:]
        if let previous, let elapsed {
            for report in previous {
                if let cpu = report.cpu {
                    baselines[report.name] = CpuBaseline(cpu: cpu, elapsed: elapsed)
                }
            }
        }
        return lines(reports: reports, baselines: baselines, context: context)
    }

    /// The same, with a baseline per daemon (`DiagnosticsHistory`), each with
    /// its own age.
    public static func lines(
        reports: [DaemonReport], baselines: [String: CpuBaseline],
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
            lines.append(cpuLine(report.name, after: after, baseline: baselines[report.name]))
        }
        if cpuShown { lines.append(AdviceLine(symbol: .info, text: upperBound)) }
        return lines
    }

    /// The daemon's report decides; the stored switches only explain it.
    /// "Processing" needs evidence: a config applied (`active`) and audio
    /// equalized in the last 10 s (`last_render`). Stream counts alone only
    /// say which units the daemon knows.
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
        let processing = status.active != 0 && isRecent(status.last_render)
        let stillPrevious = AdviceLine(
            symbol: .warn,
            text: "\(name) is still processing the previous settings; "
                + "your last change wasn't applied")
        let switchOff =
            context.masterOn
            ? "the EQ for \(context.outputName) is off" : "the master switch is off"
        if status.active != 0, let published = context.wireGeneration {
            // Exact: the daemon's applied generation against the one published
            // (uint16, wraps; only equality matters).
            if status.generation != published { return stillPrevious }
            // Applied, but is it what the store says? A publish that failed
            // before writing (lock timeout, unreadable header) leaves the
            // previous config, generation and all, on the wire.
            if let publishedOn = context.wireEnabled, publishedOn != context.eqOn {
                return stillPrevious
            }
            if !context.eqOn {
                // Applied, and off on purpose: a recent render is the fade-out.
                return AdviceLine(symbol: .info, text: "\(notProcessing): \(switchOff)")
            }
        } else if !context.eqOn {
            // The header could not be read (never published since boot, or a
            // publish in progress): fall back to timing. A render in the last
            // 10 s with the switch stored off means the change didn't land,
            // though up to 10 s after a successful "off" the fade-out still
            // counts as recent.
            if processing { return stillPrevious }
            return AdviceLine(symbol: .warn, text: "\(notProcessing): \(switchOff)")
        }
        if status.active == 0 {
            return AdviceLine(
                symbol: .warn, text: "\(notProcessing): no settings reached it, respring")
        }
        guard processing else {
            return AdviceLine(
                symbol: .info, text: "\(name) is ready; play something to check it's processing")
        }
        guard let stages = stagesText(status) else {
            return AdviceLine(symbol: .ok, text: "\(name) is processing ✓")
        }
        return AdviceLine(symbol: .ok, text: "\(name) is processing through \(stages) ✓")
    }

    /// Audio was equalized less than 10 s ago.
    private static func isRecent(_ age: geq_age) -> Bool {
        age == GEQ_AGE_UNDER_1S || age == GEQ_AGE_UNDER_10S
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

    private static func cpuLine(_ name: String, after: geq_cpu_report, baseline: CpuBaseline?)
        -> AdviceLine
    {
        if let baseline, baseline.elapsed >= minimumWindow {
            var before = baseline.cpu
            let elapsed = baseline.elapsed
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
