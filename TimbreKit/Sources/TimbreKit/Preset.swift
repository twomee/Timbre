import Foundation

/// A named list of filters: a built-in or a user preset (`id` is `builtin.<slug>` or `user.<uuid>`).
public struct Preset: Equatable {
    public var id: String
    public var name: String
    public var filters: [EQFilter]

    public init(id: String, name: String, filters: [EQFilter]) {
        self.id = id
        self.name = name
        self.filters = filters
    }

    public init?(dict: [String: Any]) {
        guard let id = dict["id"] as? String, let name = dict["name"] as? String,
            let rawFilters = dict["filters"] as? [[String: Any]]
        else { return nil }
        self.init(id: id, name: name, filters: rawFilters.compactMap(EQFilter.init(dict:)))
    }

    public var dict: [String: Any] {
        ["id": id, "name": name, "filters": filters.map(\.dict)]
    }

    public var isBuiltin: Bool { id.hasPrefix("builtin.") }

    private static let isoBands: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    /// True for a "ten-band" preset (docs/STORE.md): exactly ten PK filters at the
    /// ISO band frequencies (within 0.5 Hz) with Q 1.41 (within 0.01). The app
    /// shows such a preset as a graphic EQ and any other as a parametric one.
    public var isTenBand: Bool {
        guard filters.count == Self.isoBands.count else { return false }
        return zip(filters, Self.isoBands).allSatisfy { filter, band in
            filter.type == .peak && abs(filter.freq - band) <= 0.5 && abs(filter.q - 1.41) <= 0.01
        }
    }
}
