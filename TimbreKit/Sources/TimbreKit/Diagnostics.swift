import Foundation

#if canImport(GEQCore)
    import GEQCore
#endif

/// One audio daemon's answer to "Check my setup" (Shared/geq_status.h,
/// Shared/geq_cpu.h). A nil `status` means the daemon did not reply; a nil
/// `cpu` means it sent no CPU numbers.
public struct DaemonReport {
    public var name: String
    public var status: geq_status?
    public var cpu: geq_cpu_report?

    public init(name: String, status: geq_status?, cpu: geq_cpu_report?) {
        self.name = name
        self.status = status
        self.cpu = cpu
    }

    /// From the two notify state words. A zero word means no reply / no numbers.
    public init(name: String, statusWord: UInt64, cpuWord: UInt64) {
        var status = geq_status()
        let replied = geq_status_unpack(statusWord, &status) != 0
        var cpu = geq_cpu_report()
        if cpuWord != 0 { geq_cpu_unpack(cpuWord, &cpu) }
        self.init(name: name, status: replied ? status : nil, cpu: cpuWord != 0 ? cpu : nil)
    }
}

/// The baseline for the CPU share "since the last check": the last check that
/// carried CPU numbers, and when it was taken (seconds on a clock that keeps
/// running while the device sleeps).
public struct DiagnosticsHistory {
    private var baseline: (reports: [DaemonReport], time: TimeInterval)?

    public init() {}

    /// The baseline to compare `reports` with (nil on the first check), then
    /// makes `reports` the new baseline if any daemon sent CPU numbers. A
    /// check where nothing answered keeps the older baseline, as the pane does.
    public mutating func record(_ reports: [DaemonReport], at time: TimeInterval)
        -> (previous: [DaemonReport]?, elapsed: Double?)
    {
        let result = (previous: baseline?.reports, elapsed: baseline.map { time - $0.time })
        if reports.contains(where: { $0.cpu != nil }) { baseline = (reports, time) }
        return result
    }
}
