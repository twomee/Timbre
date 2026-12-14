import Foundation

/// The only URLs Timbre fetches from AutoEq, and the validation of an index
/// entry's relative path before any URL is built from it.
///
/// An index line is untrusted input: a path that could step outside the
/// results folder (`..`, an encoded `/` or `\`) or that is oddly shaped is
/// rejected, so every URL built here stays under `base`.
public enum AutoEqPath {
    /// AutoEq's results folder. Every request is under it.
    public static let base = URL(
        string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/")!

    /// The longest decoded path accepted, in UTF-8 bytes (segments plus separators).
    public static let maxLength = 512

    /// A path segment may hold any character except a separator.
    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/")
        return set
    }()

    /// The decoded segments of an index link such as
    /// `./crinacle/711%20in-ear/1Custom%20SA02`, or nil when it is not a safe
    /// 2- or 3-segment path.
    ///
    /// The raw path is split on its literal `/` first and each segment is
    /// decoded on its own, so an encoded `%2F` stays inside its segment and is
    /// then rejected rather than becoming a separator.
    public static func validate(_ raw: String) -> [String]? {
        let trimmed = raw.hasPrefix("./") ? String(raw.dropFirst(2)) : raw
        var segments: [String] = []
        for piece in trimmed.split(separator: "/", omittingEmptySubsequences: false) {
            guard let decoded = String(piece).removingPercentEncoding else { return nil }
            segments.append(decoded)
        }
        return isValid(segments) ? segments : nil
    }

    /// Whether decoded segments are safe to put in a URL:
    /// - 2 or 3 of them, at most `maxLength` UTF-8 bytes joined;
    /// - none holding `/`, `\\`, a control or format character (only the
    ///   zero-width allowlist of `AutoEqText` passes), or a grapheme of more
    ///   than 8 scalars;
    /// - none empty, `.` or `..`, also once zero-width characters are removed,
    ///   so no hop that strips them can turn a segment into a traversal.
    public static func isValid(_ segments: [String]) -> Bool {
        guard (2...3).contains(segments.count) else { return false }
        let bytes = segments.reduce(segments.count - 1) { $0 + $1.utf8.count }
        guard bytes <= maxLength else { return false }
        return segments.allSatisfy { segment in
            let visible = AutoEqText.stripZeroWidth(segment)
            return !visible.isEmpty && visible != "." && visible != ".."
                && !segment.unicodeScalars.contains { $0 == "/" || $0 == "\\" }
                && !AutoEqText.hasForbiddenScalar(segment)
                && !AutoEqText.hasOverlongGrapheme(segment)
        }
    }

    /// `<base>/<path...>/<last segment> ParametricEQ.txt`, each segment
    /// percent-encoded. `path` must be valid (`isValid`).
    public static func correctionURL(base: URL, path: [String]) -> URL {
        precondition(isValid(path), "correctionURL needs a validated path")
        let file = "\(path[path.count - 1]) ParametricEQ.txt"
        return url(base: base, relative: (path + [file]).map(encode).joined(separator: "/"))
    }

    /// `<base>/INDEX.md`.
    public static func indexURL(base: URL) -> URL {
        url(base: base, relative: "INDEX.md")
    }

    private static func encode(_ segment: String) -> String {
        // Cannot fail: every scalar is either allowed or percent-encoded.
        segment.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? ""
    }

    private static func url(base: URL, relative: String) -> URL {
        let prefix =
            base.absoluteString.hasSuffix("/") ? base.absoluteString : base.absoluteString + "/"
        guard let url = URL(string: prefix + relative) else {
            preconditionFailure("an encoded path always forms a URL")
        }
        return url
    }
}
