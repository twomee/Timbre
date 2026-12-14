import Foundation

/// A device's imported headphone correction (docs/STORE.md, `profile.<id>.correction`).
public struct Correction: Equatable {
    public var source: String?
    public var model: String?
    public var rig: String?
    public var fetchedAt: Date?
    public var preampDb: Double
    public var filters: [EQFilter]

    public init(
        source: String? = nil, model: String? = nil, rig: String? = nil, fetchedAt: Date? = nil,
        preampDb: Double = 0, filters: [EQFilter]
    ) {
        self.source = source
        self.model = model
        self.rig = rig
        self.fetchedAt = fetchedAt
        self.preampDb = preampDb
        self.filters = filters
    }

    /// Nil when there is no `filters` array or none of its entries decodes to an
    /// enabled filter: such a correction is ignored by the engine too, preamp included.
    public init?(dict: [String: Any]) {
        guard let rawFilters = dict["filters"] as? [[String: Any]] else { return nil }
        let filters = rawFilters.compactMap(EQFilter.init(dict:))
        guard filters.contains(where: \.enabled) else { return nil }
        let preamp = (dict["preampDb"] as? NSNumber)?.doubleValue ?? 0
        self.init(
            source: dict["source"] as? String,
            model: dict["model"] as? String,
            rig: dict["rig"] as? String,
            fetchedAt: dict["fetchedAt"] as? Date,
            preampDb: preamp.isFinite ? FilterLimits.clamp(preamp, to: FilterLimits.preamp) : 0,
            filters: filters)
    }

    public var dict: [String: Any] {
        var result: [String: Any] = ["preampDb": preampDb, "filters": filters.map(\.dict)]
        result["source"] = source
        result["model"] = model
        result["rig"] = rig
        result["fetchedAt"] = fetchedAt
        return result
    }
}
