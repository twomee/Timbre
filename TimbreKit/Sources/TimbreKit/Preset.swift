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
}
