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
}
