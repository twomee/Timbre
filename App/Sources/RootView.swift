import SwiftUI

// RootTab (the tabs, their order and the timbre:// deep link) is in TimbreKit.

struct RootView: View {
    @Binding var selection: RootTab
    @ObservedObject var model: AppModel
    @ObservedObject var check: CheckSetupModel
    @ObservedObject var find: FindModel
    @ObservedObject var permission: NotificationPermissionModel

    var body: some View {
        TabView(selection: $selection) {
            ForEach(RootTab.allCases, id: \.self) { tab in
                screen(for: tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                    .tag(tab)
            }
        }
        // Every "open Find" goes through the model (the EQ screen's empty
        // CORRECTION row with AppModel.correctionSearchQuery, a timbre://find link or a
        // notification tap), with the search text when it has one. A request
        // made before this view existed (a cold launch) is taken on appear.
        .onChange(of: model.openFindRequests) { _ in openPendingFind() }
        .onAppear(perform: openPendingFind)
        // The AutoEq index is asked for once per entry into Find. The rule is
        // FindModel.tabSelected's (tested there); a view's onAppear or task
        // could run again whenever SwiftUI rebuilds it, so never call open here.
        .onChange(of: selection) { find.tabSelected($0) }
    }

    private func openPendingFind() {
        guard let query = model.takePendingFind() else { return }
        // Every request states the search text: "" (the speaker's or an
        // adapter's empty CORRECTION row, "Replace from Find", a bare link)
        // clears an older one, so Find opens to the plain list. Filled in
        // even with search off: the field is hidden and nothing is fetched
        // (FindModel), but the text is there when search is turned on.
        find.query = query
        selection = .find
    }

    @ViewBuilder
    private func screen(for tab: RootTab) -> some View {
        switch tab {
        case .eq: EQView(model: model)
        case .outputs: OutputsView(model: model)
        case .settings:
            SettingsView(model: model, check: check, find: find, permission: permission)
        case .find: FindView(model: model, find: find)
        }
    }
}
