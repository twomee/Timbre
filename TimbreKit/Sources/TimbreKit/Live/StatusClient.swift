import Foundation

#if canImport(TimbreStoreObjC)
    import TimbreStoreObjC
#endif

/// `StatusChecking` over TMBStatusProbe, the request/reply code the Settings
/// pane uses too: it holds the cross-process check lock, clears the reply
/// words, posts the request and waits for the replies (300 ms at most) on its
/// own serial queue. This side only awaits the result, so the main actor is
/// never blocked.
///
/// Thin glue, untested by design: the protocol is tested in
/// tests/objc/TMBStatusProbeTests.m and the advice in DiagnosticsAdviceTests.
public final class StatusClient: StatusChecking {
    public init() {}

    public func check() async -> StatusCheckResult {
        await withCheckedContinuation { continuation in
            TMBStatusProbe.check { result in
                continuation.resume(returning: Self.convert(result))
            }
        }
    }

    private static func convert(_ result: TMBCheckResult) -> StatusCheckResult {
        if result.busy { return .busy }
        let reports = result.samples.map {
            DaemonReport(name: $0.name, statusWord: $0.statusWord, cpuWord: $0.cpuWord)
        }
        return .reports(
            reports, time: result.samples.first?.uptime ?? 0,
            wireGeneration: result.hasWireGeneration ? result.wireGeneration : nil,
            wireEnabled: result.hasWireGeneration ? result.wireEnabled : nil)
    }
}
