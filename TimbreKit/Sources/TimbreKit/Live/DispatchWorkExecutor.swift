import Foundation

/// The live `WorkExecutor`: a serial background queue and the main queue.
///
/// Thin glue, untested by design: `LatestWinsCoalescer` is tested with ManualExecutor.
public final class DispatchWorkExecutor: WorkExecutor {
    private let queue = DispatchQueue(label: "com.timbreeq.app.curve", qos: .userInitiated)

    public init() {}

    public func runInBackground(_ work: @escaping () -> Void) { queue.async(execute: work) }

    public func runOnMain(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: work) }
}
