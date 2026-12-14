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
        // The EQ screen's empty CORRECTION row asks for Find through the model.
        .onChange(of: model.openFindRequests) { _ in selection = .find }
    }

    @ViewBuilder
    private func screen(for tab: RootTab) -> some View {
        switch tab {
        case .eq: EQView(model: model)
        case .outputs: OutputsView(model: model)
        case .settings: SettingsView(model: model, check: check)
        case .find: FindView(model: model)
        }
    }
}
