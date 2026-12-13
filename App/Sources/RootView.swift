import SwiftUI

// RootTab (the tabs, their order and the timbre:// deep link) is in TimbreKit.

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
