import SwiftUI

@main
struct TimbreApp: App {
    @State private var selectedTab: RootTab = .eq
    @StateObject private var model = TimbreApp.makeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(selection: $selectedTab, model: model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { url in
                    // Unknown URLs are ignored: the app is already open, which is
                    // all a malformed link can ask for.
                    if let tab = RootTab(url: url) {
                        selectedTab = tab
                    }
                }
        }
        .onChange(of: scenePhase) { phase in
            // A route change while the app was suspended may never have been
            // delivered: re-read the output and the store on every return.
            if phase == .active { model.reload() }
        }
    }

    /// The app's one model, over the live store, publisher and route.
    @MainActor
    private static func makeModel() -> AppModel {
        let timing = MainQueueTiming()
        return AppModel(
            store: TMBStoreAdapter(), publisher: TMBPublisherAdapter(),
            outputs: TMBOutputsAdapter(), clock: timing, scheduler: timing)
    }
}
