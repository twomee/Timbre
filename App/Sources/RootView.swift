import SwiftUI

// RootTab (the tabs, their order and the timbre:// deep link) is in TimbreKit.

struct RootView: View {
    @Binding var selection: RootTab
    @ObservedObject var model: AppModel
    @ObservedObject var check: CheckSetupModel
    @ObservedObject var find: FindModel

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
        // The AutoEq index is asked for once per entry into Find. The rule is
        // FindModel.tabSelected's (tested there); a view's onAppear or task
        // could run again whenever SwiftUI rebuilds it, so never call open here.
        .onChange(of: selection) { find.tabSelected($0) }
    }

    @ViewBuilder
    private func screen(for tab: RootTab) -> some View {
        switch tab {
        case .eq: EQView(model: model)
        case .outputs: OutputsView(model: model)
        case .settings: SettingsView(model: model, check: check, find: find)
        case .find: FindView(model: model, find: find)
        }
    }
}
