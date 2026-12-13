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

/// One daemon's CPU baseline: its last good sample and how long ago it was taken.
public struct CpuBaseline {
    public var cpu: geq_cpu_report
    public var elapsed: Double

    public init(cpu: geq_cpu_report, elapsed: Double) {
        self.cpu = cpu
        self.elapsed = elapsed
    }
}

/// The baselines for the CPU share "since the last check", per daemon, as
/// the pane keeps them: each daemon's last sample that carried CPU numbers
/// and when it was taken (seconds on a clock that keeps running while the
/// device sleeps). A daemon that misses a check keeps its older sample.
public struct DiagnosticsHistory {
    private var samples: [String: (cpu: geq_cpu_report, time: TimeInterval)] = [:]

    public init() {}

    /// The baselines to compare `reports` with (empty on the first check),
    /// then records every daemon in `reports` that sent CPU numbers.
    public mutating func record(_ reports: [DaemonReport], at time: TimeInterval)
        -> [String: CpuBaseline]
    {
        let baselines = samples.mapValues { CpuBaseline(cpu: $0.cpu, elapsed: time - $0.time) }
        for report in reports {
            if let cpu = report.cpu { samples[report.name] = (cpu, time) }
        }
        return baselines
    }
}
