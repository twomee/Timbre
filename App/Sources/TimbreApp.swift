import SwiftUI

@main
struct TimbreApp: App {
    @State private var selectedTab: RootTab = .eq

    var body: some Scene {
        WindowGroup {
            RootView(selection: $selectedTab)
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
    }
}
