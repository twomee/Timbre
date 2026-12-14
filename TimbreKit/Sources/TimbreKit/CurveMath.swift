import CoreGraphics
import Foundation

/// Pure geometry of the EQ graph: a log frequency axis (20 Hz...20 kHz) and a linear dB axis.
public struct CurveMath {
    public static let minFreq = 20.0
    public static let maxFreq = 20000.0
    public static let defaultRange = 24.0

    public static let gridFrequencies: [Double] = [100, 1000, 5000, 10000]
    public static let gridLabels: [String] = ["100", "1k", "5k", "10k"]

    private static let octaveSpan = log(maxFreq / minFreq)

    /// x position of `freq` in a view `width` wide; out-of-range frequencies clamp to the edges.
    public static func x(forFreq freq: Double, width: Double) -> Double {
        guard freq.isFinite, width.isFinite else { return 0 }
        let clamped = min(max(freq, minFreq), maxFreq)
        return log(clamped / minFreq) / octaveSpan * width
    }

    public static func freq(forX x: Double, width: Double) -> Double {
        guard x.isFinite, width.isFinite, width > 0 else { return minFreq }
        let fraction = min(max(x / width, 0), 1)
        return minFreq * exp(fraction * octaveSpan)
    }

    /// y position of `db` (+range at the top, -range at the bottom); clamps to the edges.
    public static func y(forDb db: Double, height: Double, range: Double = defaultRange) -> Double {
        guard db.isFinite, height.isFinite else { return height.isFinite ? height / 2 : 0 }
        let clamped = min(max(db, -range), range)
        return (range - clamped) / (2 * range) * height
    }

    public static func db(forY y: Double, height: Double, range: Double = defaultRange) -> Double {
        guard y.isFinite, height.isFinite, height > 0 else { return 0 }
        let fraction = min(max(y / height, 0), 1)
        return range - fraction * 2 * range
    }

    /// Index of the point nearest to `target`, or nil when none is within `maxDistance`.
    public static func nearestPoint(to target: CGPoint, points: [CGPoint], maxDistance: Double)
        -> Int?
    {
        var best: (index: Int, distance: Double)?
        for (index, point) in points.enumerated() {
            let distance = Double(hypot(point.x - target.x, point.y - target.y))
            if distance <= maxDistance, distance < (best?.distance ?? .infinity) {
                best = (index, distance)
            }
        }
        return best?.index
    }

    // MARK: - Gestures

    /// How far (in points) from a filter's dot a touch still grabs it.
    public static let hitRadius = 28.0

    /// Where a filter at `freq` / `gain` is drawn in a view of `size`.
    public static func point(freq: Double, gain: Double, in size: CGSize) -> CGPoint {
        CGPoint(
            x: x(forFreq: freq, width: Double(size.width)),
            y: y(forDb: gain, height: Double(size.height)))
    }

    /// The filter values a touch at `location` stands for, clamped to the filter limits.
    public static func value(at location: CGPoint, in size: CGSize) -> CurveValue {
        let freq = freq(forX: Double(location.x), width: Double(size.width))
        let gain = db(forY: Double(location.y), height: Double(size.height))
        return CurveValue(
            freq: FilterLimits.clamp(freq, to: FilterLimits.freq),
            gain: FilterLimits.clamp(gain, to: FilterLimits.gain))
    }

    /// A drag that grabbed the dot at `origin` and moved by `translation`:
    /// vertical is gain, horizontal is frequency (on the log axis).
    public static func dragged(from origin: CGPoint, by translation: CGSize, in size: CGSize)
        -> CurveValue
    {
        value(
            at: CGPoint(x: origin.x + translation.width, y: origin.y + translation.height),
            in: size)
    }

    /// The Q after a pinch of `scale` that started at `startQ`. Spreading the
    /// fingers widens the filter (a lower Q). An unusable scale keeps `startQ`.
    public static func pinchedQ(from startQ: Double, scale: Double) -> Double {
        guard scale.isFinite, scale > 0 else { return startQ }
        return FilterLimits.clamp(startQ / scale, to: FilterLimits.q)
    }

    /// True when a value moving `from` -> `to` reaches or passes 0 dB (for a haptic tick).
    public static func crossesZero(from old: Double, to new: Double) -> Bool {
        guard old != 0 else { return false }
        return old > 0 ? new <= 0 : new >= 0
    }

    /// The gain a filter's dot is drawn at. Low- and high-pass filters have no
    /// gain (the engine ignores it), so their dots sit on the 0 dB line.
    public static func drawnGain(of filter: EQFilter) -> Double {
        isPass(filter.type) ? 0 : filter.gain
    }

    private static func isPass(_ type: FilterType) -> Bool {
        type == .lowPass || type == .highPass
    }

    /// Where `filter`'s dot is drawn.
    public static func point(of filter: EQFilter, in size: CGSize) -> CGPoint {
        point(freq: filter.freq, gain: drawnGain(of: filter), in: size)
    }

    /// A drag of `filter` whose dot was at `origin`. A pass filter moves only
    /// sideways: its stored gain is kept.
    public static func dragged(
        _ filter: EQFilter, from origin: CGPoint, by translation: CGSize, in size: CGSize
    ) -> CurveValue {
        var value = dragged(from: origin, by: translation, in: size)
        if isPass(filter.type) { value.gain = filter.gain }
        return value
    }

    /// The filter whose dot is nearest to `location`, within `hitRadius`.
    public static func filterIndex(at location: CGPoint, filters: [EQFilter], in size: CGSize)
        -> Int?
    {
        let points = filters.map { point(of: $0, in: size) }
        return nearestPoint(to: location, points: points, maxDistance: hitRadius)
    }
}

/// A frequency and gain picked on the graph.
public struct CurveValue: Equatable {
    public var freq: Double
    public var gain: Double

    public init(freq: Double, gain: Double) {
        self.freq = freq
        self.gain = gain
    }
}
