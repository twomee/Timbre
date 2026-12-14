import Combine

/// The two curves of the EQ screen, computed off the main thread: the
/// combined shape of both layers and the correction alone. The view calls
/// `update` whenever the filters change (at most once per drag event, which
/// UIKit delivers once per frame) and only draws what is published here.
@MainActor
public final class CurveModel: ObservableObject {
    /// dB at each frequency of the layers' shape (`EngineBridge.shapeDb`).
    public typealias Shape =
        @Sendable (
            _ correction: [EQFilter], _ sound: [EQFilter], _ freqs: [Double]
        ) -> [Double]

    /// Points on the log frequency grid, 20 Hz...20 kHz.
    public static let pointCount = 256

    public let freqs = EngineBridge.logFrequencies(count: pointCount)
    /// dB of Correction + Sound at each of `freqs`.
    @Published public private(set) var combined: [Double]
    /// dB of the correction alone; nil when there is no enabled correction filter.
    @Published public private(set) var correctionOnly: [Double]?

    private struct Request: Equatable {
        var correction: [EQFilter]
        var sound: [EQFilter]
    }

    private struct Curves {
        var combined: [Double]
        var correction: [Double]?
    }

    /// The last correction curve computed, reused while the correction is
    /// unchanged (a Sound drag then costs one curve, not two). Touched only by
    /// the compute closure, which the coalescer never runs twice at once, and
    /// each run starts after the previous one was handed back on main.
    private final class CorrectionCache: @unchecked Sendable {
        var input: [EQFilter]?
        var curve: [Double]?
    }

    private var lastRequest: Request?
    private var coalescer: LatestWinsCoalescer<Request, Curves>!

    public init(
        executor: WorkExecutor,
        shape: @escaping Shape = { EngineBridge.shapeDb(correction: $0, sound: $1, at: $2) }
    ) {
        combined = Array(repeating: 0, count: Self.pointCount)
        let freqs = self.freqs
        let cache = CorrectionCache()
        coalescer = LatestWinsCoalescer(
            executor: executor,
            compute: { @Sendable request in
                let combined = shape(request.correction, request.sound, freqs)
                guard request.correction.contains(where: \.enabled) else {
                    return Curves(combined: combined, correction: nil)
                }
                if cache.input != request.correction {
                    cache.curve = shape(request.correction, [], freqs)
                    cache.input = request.correction
                }
                return Curves(combined: combined, correction: cache.curve)
            },
            deliver: { [weak self] curves in
                self?.combined = curves.combined
                self?.correctionOnly = curves.correction
            })
    }

    /// Asks for both curves of these layers. The same layers as the last call are not recomputed.
    public func update(correction: [EQFilter], sound: [EQFilter]) {
        let request = Request(correction: correction, sound: sound)
        guard request != lastRequest else { return }
        lastRequest = request
        coalescer.submit(request)
    }
}
