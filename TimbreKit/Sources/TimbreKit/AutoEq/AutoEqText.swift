import Foundation

/// Character rules shared by path validation, the index parser and search.
enum AutoEqText {
    /// The zero-width characters AutoEq names are known to contain (one real
    /// entry ends in U+200B). Allowed inside path segments, where they are
    /// percent-encoded and matched literally by the server; stripped from
    /// everything shown or searched. Nothing else invisible is allowed: bidi
    /// marks (U+200E, U+200F, U+202A-U+202E, U+2066-U+2069, U+061C), tags and
    /// every other format or control character stay rejected.
    static let zeroWidth: Set<Unicode.Scalar> = [
        "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}",
    ]

    /// Cc (C0 and C1) and Cf, minus the zero-width allowlist.
    private static let forbidden: CharacterSet = {
        var set = CharacterSet.controlCharacters
        for scalar in zeroWidth { set.remove(scalar) }
        return set
    }()

    /// More scalars than this in one grapheme is combining-mark abuse ("Zalgo"):
    /// it hides unbounded text inside what counts as one character.
    static let maxScalarsPerGrapheme = 8

    static func stripZeroWidth(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: zeroWidth.contains) else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.lazy.filter { !zeroWidth.contains($0) })
        return String(scalars)
    }

    /// No control or format character outside the allowlist.
    static func hasForbiddenScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { forbidden.contains($0) }
    }

    static func hasOverlongGrapheme(_ text: String) -> Bool {
        text.contains { $0.unicodeScalars.count > maxScalarsPerGrapheme }
    }
}
