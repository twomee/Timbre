import Combine
import UIKit
import UserNotifications
import os

/// Handles the Home Screen quick actions and owns the app's one model.
///
/// Where a quick action arrives (ADR 0004): a SwiftUI app is scene-based, so
/// UIKit hands a cold launch's shortcut to the scene's connection options and
/// a warm one to `windowScene(_:performActionFor:completionHandler:)`, both on
/// `SceneDelegate`, which Info.plist declares (UISceneConfigurations), so a
/// restored scene session has it too. `launchOptions` is checked as well;
/// `QuickActionDispatcher` runs a cold launch's action exactly once.
///
/// A cold action runs before the model and any view exist (`ColdQuickAction`):
/// it writes the store, then publishes and waits at most 0.5 s, so a crash in
/// the UI cannot stop it. The model is built on first use, by the first view,
/// and reads what was saved. A warm action goes through the model.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// The live delegate. `UIApplication.shared.delegate` is SwiftUI's own
    /// adaptor, not this object, so the scene delegate reaches it here.
    private(set) static weak var current: AppDelegate?

    static let log = Logger(subsystem: "com.timbreeq", category: "quick-actions")

    /// Built when the first view asks for it, which is after the scene has
    /// connected and any cold quick action has run.
    private(set) lazy var model: AppModel = {
        let model = AppDelegate.makeModel()
        AppDelegate.log.info("model built")
        modelBuilt = true
        observeShortcutItems(of: model)
        return model
    }()
    private var modelBuilt = false
    private lazy var quickActions = QuickActionDispatcher(
        cold: { [weak self] in self?.performCold($0) },
        warm: { [weak self] action in
            AppDelegate.log.info("quick action \(action.rawValue, privacy: .public) (warm)")
            self?.model.perform(action)
        })
    private var shortcutSubscription: AnyCancellable?

    override init() {
        super.init()
        AppDelegate.current = self
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Which delegate each kept scene session will get: a device run then
        // shows whether a session restored from an older build lacks it.
        for session in application.openSessions {
            let delegate = session.configuration.delegateClass.map { String(describing: $0) }
            AppDelegate.log.info(
                "open session \(session.persistentIdentifier, privacy: .public) delegate \(delegate ?? "none", privacy: .public)"
            )
        }
        // Taps on SpringBoard's "Find a correction for <name>?" arrive here;
        // set before launch ends so a cold launch's tap is delivered too.
        UNUserNotificationCenter.current().delegate = self
        let item = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem
        if item != nil { AppDelegate.log.info("shortcut delivered in launchOptions") }
        // false: handled here, so UIKit must not also deliver it as an action.
        return !quickActions.handleLaunch(type: item?.type)
    }

    /// Info.plist declares the same class, but SwiftUI's own app delegate
    /// answers this call with its default configuration unless this delegate
    /// does, so the plist alone is not enough (seen on the Simulator: no
    /// scene callbacks, the quick action lost). Called for a new scene session.
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: "Default Configuration", sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// A cold launch: the scene is connecting. Runs before the first view
    /// builds the model (checked on the Simulator by the log order).
    fileprivate func sceneConnected(with item: UIApplicationShortcutItem?) {
        if item != nil { AppDelegate.log.info("shortcut delivered at scene connection") }
        _ = quickActions.handleSceneConnection(type: item?.type)
    }

    /// The app was running (or suspended) when the action was chosen.
    fileprivate func performWhileRunning(_ item: UIApplicationShortcutItem) -> Bool {
        AppDelegate.log.info("shortcut delivered to the running scene")
        return quickActions.handleWhileRunning(type: item.type)
    }

    /// Store, then a bounded publish, with no model. If the model already
    /// exists (a scene reconnecting in a live process), it re-reads the store.
    private func performCold(_ action: QuickAction) {
        let result = ColdQuickAction.apply(
            action, store: TMBStoreAdapter(), publisher: TMBBlockingPublisher())
        AppDelegate.log.info(
            "quick action \(action.rawValue, privacy: .public) (cold): \(String(describing: result), privacy: .public)"
        )
        if modelBuilt { model.reload() }
    }

    /// The dynamic items follow the master switch: set now with the stored
    /// value, then on every change, from the app or a quick action.
    private func observeShortcutItems(of model: AppModel) {
        shortcutSubscription = model.$globals.map(\.enabled).removeDuplicates()
            .sink { enabled in
                UIApplication.shared.shortcutItems = QuickAction.items(enabled: enabled).map {
                    UIApplicationShortcutItem(
                        type: $0.rawValue, localizedTitle: $0.title, localizedSubtitle: nil,
                        icon: UIApplicationShortcutIcon(systemImageName: $0.systemImage))
                }
            }
    }

    /// The app's one model, over the live store, publisher and route.
    private static func makeModel() -> AppModel {
        let timing = MainQueueTiming()
        var outputs: OutputProviding = TMBOutputsAdapter()
        #if DEBUG && targetEnvironment(simulator)
            outputs = SimulatedOutputs(
                wrapping: outputs, environment: ProcessInfo.processInfo.environment)
        #endif
        return AppModel(
            store: TMBStoreAdapter(), publisher: makePublisher(),
            outputs: outputs, clock: timing, scheduler: timing,
            dismissals: UserDefaultsNewDevicePrompt())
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

/// SpringBoard's new-device notification (Tweak/TMBNewDeviceNotifier.m),
/// posted for this app's bundle id.
extension AppDelegate: UNUserNotificationCenterDelegate {
    /// A tap opens Find with the device's name, through the same request as
    /// a timbre://find link. A notification with no such link just opens the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let query = NewDeviceNotification.findQuery(
            userInfo: response.notification.request.content.userInfo)
        Task { @MainActor in
            if let query {
                AppDelegate.log.info("new-device notification opened")
                self.model.requestFind(query: query)
            }
            completionHandler()
        }
    }

    /// While the app is open the offer is still shown: the user may be on
    /// another tab, and the banner on EQ says the same.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}

/// Receives the scene's quick actions. SwiftUI still builds and owns the window.
@MainActor
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let delegate = AppDelegate.current else {
            AppDelegate.log.fault("scene connected with no app delegate; quick action dropped")
            return
        }
        delegate.sceneConnected(with: connectionOptions.shortcutItem)
    }

    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard let delegate = AppDelegate.current else {
            AppDelegate.log.fault("quick action with no app delegate; dropped")
            completionHandler(false)
            return
        }
        completionHandler(delegate.performWhileRunning(shortcutItem))
    }
}

#if TIMBRE_SIM_DEBUG
    private final class AlwaysSucceedingPublisher: Publishing {
        func publishCurrentOutput(completion: @escaping (Bool) -> Void) {
            DispatchQueue.main.async { completion(true) }
        }
    }
#endif
