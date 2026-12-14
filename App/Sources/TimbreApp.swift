import SwiftUI

@main
struct TimbreApp: App {
    /// Owns the Home Screen quick actions and the model. The model is lazy on
    /// purpose: the first view builds it, after any cold quick action has run,
    /// so a model-layer crash cannot stop that safety net.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var selectedTab: RootTab = .eq
    @StateObject private var check = CheckSetupModel(
        client: BackgroundStatusClient(wrapping: StatusClient()))
    @StateObject private var find = TimbreApp.makeFindModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Selected segments in the accent, as the other selected controls.
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(Theme.accent)
    }

    /// AutoEq search over the live network and cache. The cache lives in
    /// Caches (the system may purge it; the index is simply fetched again).
    private static func makeFindModel() -> FindModel {
        let directory =
            FileIndexCache.defaultDirectory()
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("autoeq")
        let client = AutoEqClient(
            fetcher: URLSessionFetcher(), cache: FileIndexCache(directory: directory))
        return FindModel(
            loader: client, setting: UserDefaultsSearchSetting(),
            executor: DispatchWorkExecutor(), scheduler: MainQueueTiming())
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                selection: $selectedTab, model: appDelegate.model, check: check, find: find
            )
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .onOpenURL { url in
                // Unknown URLs are ignored: the app is already open, which is
                // all a malformed link can ask for.
                if let query = RootTab.findQuery(in: url) {
                    // timbre://find?q=: the query first, then the same
                    // path as the EQ screen's "open Find".
                    // With search off the field is hidden: no query to keep.
                    if !query.isEmpty, find.searchEnabled { find.query = query }
                    appDelegate.model.requestFind()
                } else if let tab = RootTab(url: url) {
                    selectedTab = tab
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            // A route change while the app was suspended may never have been
            // delivered: re-read the output and the store on every return.
            if phase == .active { appDelegate.model.reload() }
        }
    }
}
