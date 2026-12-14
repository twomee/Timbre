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
    /// The new-device offer's permission card. App-local memory, live iOS status.
    @StateObject private var permission = NotificationPermissionModel(
        authorizer: UserNotificationAuthorizer(), memory: UserDefaultsNotificationCardMemory())
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Selected segments in the accent, as the other selected controls.
        UISegmentedControl.appearance().selectedSegmentTintColor = UIColor(Theme.accent)
    }

    /// AutoEq search over the live network and cache. The cache lives in
    /// Caches (the system may purge it; the index is simply fetched again).
    /// A build with AUTOEQ_SEARCH=0 makes no client at all: App/Makefile
    /// leaves the network adapters out of the binary.
    private static func makeFindModel() -> FindModel {
        #if TIMBRE_NO_AUTOEQ_SEARCH
            return FindModel(
                loader: DisabledAutoEqLoader(), setting: DisabledSearchSetting(),
                executor: DispatchWorkExecutor(), scheduler: MainQueueTiming())
        #else
            let directory =
                FileIndexCache.defaultDirectory()
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("autoeq")
            let client = AutoEqClient(
                fetcher: URLSessionFetcher(), cache: FileIndexCache(directory: directory))
            return FindModel(
                loader: client, setting: UserDefaultsSearchSetting(),
                executor: DispatchWorkExecutor(), scheduler: MainQueueTiming())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                selection: $selectedTab, model: appDelegate.model, check: check, find: find,
                permission: permission
            )
            // Read once at launch; never asks (NotificationPermissionModel).
            .task { await permission.refresh() }
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .onOpenURL { url in
                // Unknown URLs are ignored: the app is already open, which is
                // all a malformed link can ask for.
                if let query = RootTab.findQuery(in: url) {
                    // timbre://find?q=: the same path as the EQ screen's
                    // "open Find", carrying the query.
                    appDelegate.model.requestFind(query: query)
                } else if let tab = RootTab(url: url) {
                    selectedTab = tab
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            // A route change while the app was suspended may never have been
            // delivered: re-read the output and the store on every return.
            // The notification permission may have changed in iOS Settings.
            if phase == .active {
                appDelegate.model.reload()
                Task { await permission.refresh() }
            }
        }
    }
}
