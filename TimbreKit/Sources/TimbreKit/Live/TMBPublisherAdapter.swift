import Foundation
import TimbreStoreObjC
import os

/// `Publishing` over TMBPublisher's blocking `publishForOutput:`, run on a
/// private serial queue so it never blocks the main thread.
///
/// Thin glue, untested by design: TMBPublisher is tested in
/// tests/objc/TMBPublisherTests.m and the app's publishing against RecordingPublisher.
public final class TMBPublisherAdapter: Publishing {
    private let queue = DispatchQueue(label: "com.timbreeq.app.publish", qos: .userInitiated)
    private let log = Logger(subsystem: "com.timbreeq.app", category: "publish")

    public init() {}

    public func publish(for output: OutputInfo, completion: @escaping (Bool) -> Void) {
        let log = self.log
        queue.async {
            let ok: Bool
            if let route = output.tmbOutput {
                ok = TMBPublisher.publish(for: route)
            } else {
                log.error("cannot rebuild the route for \(output.deviceId, privacy: .private)")
                ok = false
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }
}
