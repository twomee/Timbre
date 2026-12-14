import Foundation

/// Local search over the index by model name.
///
/// Every word of the query must appear in the name, compared case- and
/// diacritic-insensitively and ignoring zero-width characters. Results are
/// ranked: an exact name first, then names that start with the query, then
/// the rest; index order within each rank. Pure and synchronous, so callers
/// run it off the main thread.
public enum AutoEqSearch {
    public static let defaultLimit = 50

    /// A one-off search. To search the same entries repeatedly (each
    /// keystroke), build an `AutoEqSearchIndex` once instead.
    public static func search(
        _ query: String, in entries: [AutoEqEntry], limit: Int = defaultLimit
    ) -> [AutoEqEntry] {
        AutoEqSearchIndex(entries).search(query, limit: limit)
    }

    /// Folded, zero-width-free, single-spaced: the form both sides are compared in.
    static func key(_ text: String) -> String {
        AutoEqText.stripZeroWidth(text)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Entries with their search keys computed once, so a keystroke only compares.
public struct AutoEqSearchIndex: Sendable {
    public let entries: [AutoEqEntry]
    private let keys: [String]

    public init(_ entries: [AutoEqEntry]) {
        self.entries = entries
        keys = entries.map { AutoEqSearch.key($0.name) }
    }

    public func search(_ query: String, limit: Int = AutoEqSearch.defaultLimit) -> [AutoEqEntry] {
        let phrase = AutoEqSearch.key(query)
        let words = phrase.split(separator: " ")
        guard !words.isEmpty, limit > 0 else { return [] }

        var exact: [AutoEqEntry] = []
        var prefix: [AutoEqEntry] = []
        var rest: [AutoEqEntry] = []
        for (entry, key) in zip(entries, keys) {
            guard words.allSatisfy({ key.contains($0) }) else { continue }
            if key == phrase {
                exact.append(entry)
            } else if key.hasPrefix(phrase) {
                prefix.append(entry)
            } else if rest.count < limit {
                rest.append(entry)
            }
            // Ranks fill in order, so enough exact matches end the scan.
            if exact.count >= limit { break }
        }
        return Array((exact + prefix + rest).prefix(limit))
    }
}
