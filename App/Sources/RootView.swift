import SwiftUI

/// The four tabs, in their on-screen order (Global Constraints).
enum RootTab: Hashable, CaseIterable {
    case eq
    case find
    case outputs
    case settings

    /// The URL scheme registered in Info.plist (`CFBundleURLTypes`).
    static let urlScheme = "timbre"

    /// `timbre://` (with any host or path) opens the app on the EQ tab.
    /// Returns nil for any other scheme.
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.urlScheme else { return nil }
        self = .eq
    }

    var title: String {
        switch self {
        case .eq: return "EQ"
        case .find: return "Find"
        case .outputs: return "Outputs"
        case .settings: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .eq: return "slider.vertical.3"
        case .find: return "magnifyingglass"
        case .outputs: return "headphones"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @Binding var selection: RootTab

    var body: some View {
        TabView(selection: $selection) {
            ForEach(RootTab.allCases, id: \.self) { tab in
                PlaceholderScreen(tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
    }
}

/// Stands in for each tab's screen until it is built.
private struct PlaceholderScreen: View {
    let tab: RootTab

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Text(tab.title)
                .font(.title2.weight(.semibold))
                .foregroundColor(Theme.secondaryAccent)
                .padding(24)
                .timbreCard()
        }
    }
}
