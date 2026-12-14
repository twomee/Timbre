import Foundation

/// Local search over the index by model name.
///
/// Every word of the query must appear in the name, compared case- and
/// diacritic-insensitively. Results are ranked: an exact name first, then
/// names that start with the query, then the rest; index order within each
/// rank. Pure and synchronous, so callers run it off the main thread.
public enum AutoEqSearch {
    public static let defaultLimit = 50

    public static func search(
        _ query: String, in entries: [AutoEqEntry], limit: Int = defaultLimit
    ) -> [AutoEqEntry] {
        let words = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, limit > 0 else { return [] }
        let phrase = words.joined(separator: " ")

        var exact: [AutoEqEntry] = []
        var prefix: [AutoEqEntry] = []
        var rest: [AutoEqEntry] = []
        for entry in entries {
            let name = fold(entry.name)
            guard words.allSatisfy({ name.contains($0) }) else { continue }
            let normalized = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if normalized == phrase {
                exact.append(entry)
            } else if normalized.hasPrefix(phrase) {
                prefix.append(entry)
            } else if rest.count < limit {
                rest.append(entry)
            }
            // Ranks fill in order, so enough exact matches end the scan.
            if exact.count >= limit { break }
        }
        return Array((exact + prefix + rest).prefix(limit))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
