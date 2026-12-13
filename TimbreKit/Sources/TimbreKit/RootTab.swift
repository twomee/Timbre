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

    /// `timbre://` (with any host or path) opens the app on the EQ tab.
    /// Returns nil for any other scheme.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.urlScheme else { return nil }
        self = .eq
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
