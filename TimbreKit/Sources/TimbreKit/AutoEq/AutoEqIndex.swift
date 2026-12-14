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
/// bullet that does not match, whose path fails `AutoEqPath.validate`, or
/// whose text is empty, too long or holds control characters, is skipped and
/// counted.
public enum AutoEqIndex {
    /// The longest name, source or rig accepted, in characters.
    public static let maxFieldLength = 256

    public static func parse(_ data: Data) -> (entries: [AutoEqEntry], skipped: Int) {
        guard var text = String(data: data, encoding: .utf8) else { return ([], 0) }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        var entries: [AutoEqEntry] = []
        var skipped = 0
        // `split` on Character treats "\r\n" as one newline.
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("- ") {
            if let entry = parseLine(line) {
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

        let name = String(line[line.index(line.startIndex, offsetBy: 3)..<nameEnd.lowerBound])
        let rawPath = "./" + line[nameEnd.upperBound..<linkEnd.lowerBound]
        let credit = line[linkEnd.upperBound...]

        let source: String
        let rig: String?
        if let on = credit.range(of: " on ") {
            source = String(credit[..<on.lowerBound])
            rig = String(credit[on.upperBound...])
        } else {
            source = String(credit)
            rig = nil
        }

        guard let path = AutoEqPath.validate(rawPath),
            [name, source, rig ?? "x"].allSatisfy(isAcceptableField)
        else { return nil }
        return AutoEqEntry(name: name, source: source, rig: rig, path: path)
    }

    private static func isAcceptableField(_ text: String) -> Bool {
        !text.isEmpty && text.count <= maxFieldLength
            && text.trimmingCharacters(in: .whitespaces) == text
            && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
