import SwiftUI

// RootTab (the tabs, their order and the timbre:// deep link) is in TimbreKit.

struct RootView: View {
    @Binding var selection: RootTab
    @ObservedObject var model: AppModel
    @ObservedObject var check: CheckSetupModel

    var body: some View {
        TabView(selection: $selection) {
            ForEach(RootTab.allCases, id: \.self) { tab in
                screen(for: tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
    }

    @ViewBuilder
    private func screen(for tab: RootTab) -> some View {
        switch tab {
        case .eq: EQView(model: model)
        case .outputs: OutputsView(model: model)
        case .settings: SettingsView(model: model, check: check)
        case .find: PlaceholderScreen(tab: tab)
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
