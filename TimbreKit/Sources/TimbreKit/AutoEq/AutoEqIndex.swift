import Foundation

/// One model in AutoEq's index.
///
/// `source` and `rig` are the text after "by" and "on" (what the user sees and
/// what a correction credits); `path` is the decoded link (what is fetched).
/// They can differ: "on 711" sits in the folder "711 in-ear".
public struct AutoEqEntry: Equatable, Hashable, Sendable {
    public let name: String
    public let source: String
    public let rig: String?
    public let path: [String]

    public init(name: String, source: String, rig: String?, path: [String]) {
        self.name = name
        self.source = source
        self.rig = rig
        self.path = path
    }
}

/// Parses AutoEq's `results/INDEX.md`, one bullet per model:
///
///     - [<name>](./<path>) by <source>[ on <rig>]
///
/// Lines that are not bullets (the header, prose, blank lines) are ignored. A
/// bullet is skipped and counted when it does not match, is longer than
/// `maxLineBytes`, has a path that fails `AutoEqPath.validate`, or a name,
/// source or rig that is empty, longer than `maxFieldBytes`, padded with
/// spaces, holds a control or format character, or a grapheme of more than 8
/// scalars. Zero-width characters are removed from the name, source and rig
/// before those checks (they stay in `path`, which is what is fetched). The
/// name must equal the model folder, the last path segment, as it does for
/// every real entry; so a line cannot label one model's file with another
/// model's name. A repeat of an entry already parsed is skipped too.
///
/// The credit is split at the first " on ": no real source contains " on "
/// (checked against the full index on 2026-12-14).
public enum AutoEqIndex {
    /// The longest name, source or rig accepted, in UTF-8 bytes.
    public static let maxFieldBytes = 256
    /// The longest bullet read at all, in UTF-8 bytes. A real line is under
    /// 400; the field limits and a fully encoded 512-byte path fit in this.
    public static let maxLineBytes = 4096

    public static func parse(_ data: Data) -> (entries: [AutoEqEntry], skipped: Int) {
        guard var text = String(data: data, encoding: .utf8) else { return ([], 0) }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        var entries: [AutoEqEntry] = []
        // A repeated entry would be a duplicate SwiftUI id in the results
        // list (the wrong row highlights): the first copy is kept.
        var seen = Set<AutoEqEntry>()
        var skipped = 0
        // `split` on Character treats "\r\n" as one newline.
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("- ") {
            if line.utf8.count <= maxLineBytes, let entry = parseLine(line),
                seen.insert(entry).inserted
            {
                entries.append(entry)
            } else {
                skipped += 1
            }
        }
        return (entries, skipped)
    }

    /// The distinct sources, in the order they first appear (for the credits).
    public static func sources(in entries: [AutoEqEntry]) -> [String] {
        var seen = Set<String>()
        return entries.map(\.source).filter { seen.insert($0).inserted }
    }

    private static func parseLine(_ line: Substring) -> AutoEqEntry? {
        guard line.hasPrefix("- ["),
            let nameEnd = line.range(of: "](./"),
            let linkEnd = line.range(of: ") by ", range: nameEnd.upperBound..<line.endIndex)
        else { return nil }

        let rawName = String(line[line.index(line.startIndex, offsetBy: 3)..<nameEnd.lowerBound])
        let rawPath = "./" + line[nameEnd.upperBound..<linkEnd.lowerBound]
        let credit = line[linkEnd.upperBound...]

        let rawSource: Substring
        let rawRig: Substring?
        if let on = credit.range(of: " on ") {
            rawSource = credit[..<on.lowerBound]
            rawRig = credit[on.upperBound...]
        } else {
            rawSource = credit
            rawRig = nil
        }

        guard let path = AutoEqPath.validate(rawPath),
            let name = displayField(rawName),
            let source = displayField(String(rawSource)),
            name == AutoEqText.stripZeroWidth(path[path.count - 1])
        else { return nil }
        var rig: String?
        if let rawRig {
            guard let field = displayField(String(rawRig)) else { return nil }
            rig = field
        }
        return AutoEqEntry(name: name, source: source, rig: rig, path: path)
    }

    /// The field with zero-width characters removed, or nil if what is left is
    /// not fit to show.
    private static func displayField(_ raw: String) -> String? {
        let text = AutoEqText.stripZeroWidth(raw)
        guard !text.isEmpty, text.utf8.count <= maxFieldBytes,
            text.trimmingCharacters(in: .whitespaces) == text,
            !AutoEqText.hasForbiddenScalar(text),
            !AutoEqText.hasOverlongGrapheme(text)
        else { return nil }
        return text
    }
}
