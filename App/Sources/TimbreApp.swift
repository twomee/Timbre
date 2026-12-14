import SwiftUI

@main
struct TimbreApp: App {
    @State private var selectedTab: RootTab = .eq
    @StateObject private var model = TimbreApp.makeModel()
    @StateObject private var check = CheckSetupModel(
        client: BackgroundStatusClient(wrapping: StatusClient()))
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(selection: $selectedTab, model: model, check: check)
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
            store: TMBStoreAdapter(), publisher: makePublisher(),
            outputs: TMBOutputsAdapter(), clock: timing, scheduler: timing)
    }

    private static func makePublisher() -> Publishing {
        #if TIMBRE_SIM_DEBUG
            // Simulator builds only (-D TIMBRE_SIM_DEBUG, never set by the Theos
            // build): the Simulator has no publish lock path, so every publish
            // fails. -alwaysPublishOK swaps in a publisher that succeeds.
            if ProcessInfo.processInfo.arguments.contains("-alwaysPublishOK") {
                return AlwaysSucceedingPublisher()
            }
        #endif
        return TMBPublisherAdapter()
    }
}

#if TIMBRE_SIM_DEBUG
    private final class AlwaysSucceedingPublisher: Publishing {
        func publishCurrentOutput(completion: @escaping (Bool) -> Void) {
            DispatchQueue.main.async { completion(true) }
        }
    }
#endif
