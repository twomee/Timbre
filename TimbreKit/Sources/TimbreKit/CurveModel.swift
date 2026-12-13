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
        /// False when `correctionOnly` already shows this correction.
        var needsCorrectionCurve: Bool
    }

    private struct Curves {
        var combined: [Double]
        /// Nil when not recomputed: the shown one stays.
        var correction: [Double]?
        var correctionInput: [EQFilter]
    }

    private var lastLayers: (correction: [EQFilter], sound: [EQFilter])?
    /// The correction `correctionOnly` was drawn from.
    private var shownCorrection: [EQFilter] = []
    private var coalescer: LatestWinsCoalescer<Request, Curves>!

    public init(
        executor: WorkExecutor,
        shape: @escaping Shape = { EngineBridge.shapeDb(correction: $0, sound: $1, at: $2) }
    ) {
        combined = Array(repeating: 0, count: Self.pointCount)
        let freqs = self.freqs
        coalescer = LatestWinsCoalescer(
            executor: executor,
            compute: { @Sendable request in
                let combined = shape(request.correction, request.sound, freqs)
                let correction =
                    request.needsCorrectionCurve ? shape(request.correction, [], freqs) : nil
                return Curves(
                    combined: combined, correction: correction,
                    correctionInput: request.correction)
            },
            deliver: { [weak self] curves in self?.show(curves) })
    }

    /// Asks for both curves of these layers. The same layers as the last call are not recomputed.
    public func update(correction: [EQFilter], sound: [EQFilter]) {
        if let last = lastLayers, last.correction == correction, last.sound == sound { return }
        lastLayers = (correction, sound)
        let hasCorrection = correction.contains(where: \.enabled)
        coalescer.submit(
            Request(
                correction: correction, sound: sound,
                needsCorrectionCurve: hasCorrection && correction != shownCorrection))
    }

    /// Only the latest request is delivered, so nothing else changed what is
    /// shown since it was submitted: a correction curve it skipped is current.
    private func show(_ curves: Curves) {
        combined = curves.combined
        if !curves.correctionInput.contains(where: \.enabled) {
            correctionOnly = nil
        } else if let correction = curves.correction {
            correctionOnly = correction
        }
        shownCorrection = curves.correctionInput
    }
}
