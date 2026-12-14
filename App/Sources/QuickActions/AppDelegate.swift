import Combine
import UIKit
import os

/// Owns the app's one model, so a Home Screen quick action can run before any
/// UI is built, and keeps the icon's quick actions in step with the master switch.
///
/// Where a quick action arrives (ADR 0004): a SwiftUI app is scene-based, so
/// UIKit hands a cold launch's shortcut to the scene's connection options and
/// a warm one to `windowScene(_:performActionFor:completionHandler:)`, both on
/// `SceneDelegate`, installed through `application(_:configurationForConnecting:options:)`.
/// `launchOptions` is checked too, for a launch UIKit delivers the old way;
/// `QuickActionDispatcher` makes sure a cold launch runs it exactly once.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The live delegate. `UIApplication.shared.delegate` is SwiftUI's own
    /// adaptor, not this object, so the scene delegate reaches it here.
    private(set) static weak var current: AppDelegate?

    static let log = Logger(subsystem: "com.timbreeq", category: "quick-actions")

    let model = AppDelegate.makeModel()
    private lazy var quickActions = QuickActionDispatcher { [weak self] action in
        AppDelegate.log.info("quick action \(action.rawValue, privacy: .public)")
        self?.model.perform(action)
    }
    private var shortcutSubscription: AnyCancellable?

    override init() {
        super.init()
        AppDelegate.current = self
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem
        if item != nil { AppDelegate.log.info("shortcut delivered in launchOptions") }
        let handled = quickActions.handleLaunch(type: item?.type)
        // Fires now with the stored value, then on every change of the master
        // switch, from the app or a quick action.
        shortcutSubscription = model.$globals.map(\.enabled).removeDuplicates()
            .sink { enabled in
                application.shortcutItems = QuickAction.items(enabled: enabled).map {
                    UIApplicationShortcutItem(
                        type: $0.rawValue, localizedTitle: $0.title, localizedSubtitle: nil,
                        icon: UIApplicationShortcutIcon(systemImageName: $0.systemImage))
                }
            }
        // false: handled here, so UIKit must not also deliver it as an action.
        return !handled
    }

    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// A cold launch: the scene is connecting, before its UI is built.
    fileprivate func sceneConnected(with item: UIApplicationShortcutItem?) {
        if item != nil { AppDelegate.log.info("shortcut delivered at scene connection") }
        _ = quickActions.handleSceneConnection(type: item?.type)
    }

    /// The app was running (or suspended) when the action was chosen.
    fileprivate func performWhileRunning(_ item: UIApplicationShortcutItem) -> Bool {
        AppDelegate.log.info("shortcut delivered to the running scene")
        return quickActions.handleWhileRunning(type: item.type)
    }

    /// The app's one model, over the live store, publisher and route.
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

/// Receives the scene's quick actions. SwiftUI still builds and owns the window.
@MainActor
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        AppDelegate.current?.sceneConnected(with: connectionOptions.shortcutItem)
    }

    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(AppDelegate.current?.performWhileRunning(shortcutItem) ?? false)
    }
}

#if TIMBRE_SIM_DEBUG
    private final class AlwaysSucceedingPublisher: Publishing {
        func publishCurrentOutput(completion: @escaping (Bool) -> Void) {
            DispatchQueue.main.async { completion(true) }
        }
    }
#endif
