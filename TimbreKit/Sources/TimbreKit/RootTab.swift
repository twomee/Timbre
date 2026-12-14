import Foundation

/// The app's four tabs, in their on-screen order (Global Constraints), and the
/// deep links that select them. In TimbreKit, not the app, so the URL handling
/// is unit-tested as it grows.
public enum RootTab: Hashable, CaseIterable {
    case eq
    case find
    case outputs
    case settings

    /// The URL scheme registered in the app's Info.plist (`CFBundleURLTypes`).
    public static let urlScheme = "timbre"

    /// The host of the Find deep link, `timbre://find?q=<text>`.
    public static let findHost = "find"
    /// The longest query a link can fill in, in characters and in Unicode
    /// scalars (so a grapheme stacked with marks cannot hide a long string).
    public static let maxFindQuery = 128

    /// `timbre://find` (any query) opens Find; any other `timbre://` URL
    /// (with any host or path) opens the app on the EQ tab. Returns nil for
    /// any other scheme.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.urlScheme else { return nil }
        self = url.host?.lowercased() == Self.findHost ? .find : .eq
    }

    /// The text of `q` in a `timbre://find` link, for the search field: "+"
    /// read as a space (form encoding), control characters removed, trimmed, at most `maxFindQuery` scalars;
    /// "" when the link has none. Nil for any other URL.
    public static func findQuery(in url: URL) -> String? {
        guard RootTab(url: url) == .find else { return nil }
        let raw =
            URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "q" }?.value ?? ""
        // A form encoder writes a space as "+"; a literal "+" arrives as %2B.
        let spaced =
            URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .percentEncodedQueryItems?.first { $0.name == "q" }?.value?
            .replacingOccurrences(of: "+", with: " ").removingPercentEncoding
        return cleanFindQuery(spaced ?? raw)
    }

    /// The rule for any text that fills Find's search field (a link's `q`, the
    /// output's name from the empty CORRECTION row): control and format
    /// characters removed, a newline read as a space, trimmed, at most
    /// `maxFindQuery` scalars.
    public static func cleanFindQuery(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(
            contentsOf: text.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) || $0 == "\n"
            })
        let cleaned = String(scalars).replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        var clipped = String.UnicodeScalarView()
        clipped.append(contentsOf: cleaned.unicodeScalars.prefix(maxFindQuery))
        // Tweak/TMBNewDeviceNotifier.m's sanitizedName: is the ObjC side of
        // this rule (stricter: it also collapses whitespace runs).
        return String(clipped).trimmingCharacters(in: .whitespaces)
    }

    public var title: String {
        switch self {
        case .eq: return "EQ"
        case .find: return "Find"
        case .outputs: return "Outputs"
        case .settings: return "Settings"
        }
    }

    /// SF Symbols available on iOS 15.
    public var systemImage: String {
        switch self {
        case .eq: return "slider.vertical.3"
        case .find: return "magnifyingglass"
        case .outputs: return "headphones"
        case .settings: return "gearshape"
        }
    }
}
