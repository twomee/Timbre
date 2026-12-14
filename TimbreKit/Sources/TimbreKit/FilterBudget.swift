import Foundation

public enum BudgetResult: Equatable {
    case ok
    case over(correction: Int, sound: Int)

    /// The text shown to the user; nil when within budget.
    public var message: String? {
        switch self {
        case .ok: return nil
        case .over(let correction, let sound):
            return
                "Correction (\(correction)) + Sound (\(sound)) is more than \(FilterBudget.limit) filters"
        }
    }
}

/// The engine runs at most 24 filters (`GEQ_MAX_FILTERS`) across Correction + Sound.
public enum FilterBudget {
    public static let limit = 24

    /// Filters that cost a biquad section: enabled ones, except peaks at (nearly) 0 dB.
    public static func cost(_ filters: [EQFilter]) -> Int {
        filters.filter { $0.enabled && !($0.type == .peak && abs($0.gain) < 0.05) }.count
    }

    public static func check(correction: [EQFilter], sound: [EQFilter]) -> BudgetResult {
        let c = cost(correction)
        let s = cost(sound)
        return c + s > limit ? .over(correction: c, sound: s) : .ok
    }
}
