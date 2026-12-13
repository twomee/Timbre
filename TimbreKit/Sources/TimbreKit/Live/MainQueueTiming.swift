import Foundation

/// The live clock and scheduler of `PublishThrottle`: monotonic uptime, and
/// work on the main queue (where AppModel runs).
///
/// Thin glue, untested by design: the throttle is tested with ManualClock.
public final class MainQueueTiming: ThrottleClock, ThrottleScheduler {
    private final class Work: ScheduledWork {
        let item: DispatchWorkItem
        init(_ item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    public init() {}

    public func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    public func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> ScheduledWork
    {
        let item = DispatchWorkItem(block: action)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return Work(item)
    }
}
