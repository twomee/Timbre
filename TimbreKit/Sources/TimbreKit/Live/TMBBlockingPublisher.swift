import Foundation

#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// `BlockingPublishing` over `+[TMBPublisher publishForCurrentOutput]`.
///
/// The publish runs on a global queue and the caller waits on a semaphore for
/// at most `timeout`. Waiting on the main thread is safe: that entry point
/// never uses the main queue (the async one completes on main, which is why
/// it is not used here). A publish still waiting for the cross-process lock
/// when the bound passes carries on and finishes on its own.
///
/// Thin glue, untested by design: the entry point is tested in
/// tests/objc/TMBPublisherTests.m and its use in QuickActionTests.
public final class TMBBlockingPublisher: BlockingPublishing {
    public init() {}

    public func publishCurrentOutput(timeout: TimeInterval) -> BlockingPublishResult {
        let done = DispatchSemaphore(value: 0)
        let ok = ResultBox(false)
        DispatchQueue.global(qos: .userInitiated).async {
            ok.value = TMBPublisher.publishForCurrentOutput()
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return .timedOut }
        return ok.value ? .published : .failed
    }
}

/// A value written on one thread and read on another after a semaphore
/// signal, which orders the two.
private final class ResultBox<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}
