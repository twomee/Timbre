import Foundation
#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// `Publishing` over `+[TMBPublisher publishForCurrentOutputAsync:]`: it runs
/// on the publisher's serial queue (never blocking the main thread), reads
/// the route and the store when it runs, coalesces requests still waiting
/// (so publishes cannot pile up behind a stalled publish lock) and skips call
/// routes. Its completion runs on the main queue.
///
/// Thin glue, untested by design: TMBPublisher is tested in
/// tests/objc/TMBPublisherTests.m and the app's publishing against RecordingPublisher.
public final class TMBPublisherAdapter: Publishing {
    public init() {}

    public func publishCurrentOutput(completion: @escaping (Bool) -> Void) {
        TMBPublisher.publish(forCurrentOutputAsync: { ok in completion(ok) })
    }
}
