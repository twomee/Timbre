import Foundation

/// Which outputs' "No correction for <name> yet" banners the user closed,
/// keyed by device id. App-local (the app's own UserDefaults), never the
/// shared domain: it is a UI preference, not something SpringBoard reads.
public protocol NewDeviceBannerDismissals: AnyObject {
    func isDismissed(deviceId: String) -> Bool
    func dismiss(deviceId: String)
}

/// Whether the user chose "Not now" on the Settings permission card. App-local.
public protocol NotificationCardMemory: AnyObject {
    var cardDismissed: Bool { get set }
}

/// The notification SpringBoard posts for a new output
/// (Tweak/TMBNewDeviceNotifier.m): its `userInfo` carries the
/// `timbre://find?q=<name>` link the app opens when it is tapped.
public enum NewDeviceNotification {
    public static let urlKey = "url"

    /// The search text of a tapped notification's link; nil when the
    /// notification carries no `timbre://find` link.
    public static func findQuery(userInfo: [AnyHashable: Any]) -> String? {
        guard let text = userInfo[urlKey] as? String, let url = URL(string: text) else {
            return nil
        }
        return RootTab.findQuery(in: url)
    }
}

/// The app's notification permission as far as the new-device offer cares.
public enum NotificationAuthorization: Equatable {
    case notDetermined
    case denied
    /// Authorized, provisional or ephemeral: SpringBoard's offer is delivered.
    case allowed
}

/// UNUserNotificationCenter for the app, behind a protocol so the rules below
/// are tested without iOS.
public protocol NotificationAuthorizing: AnyObject {
    func authorization() async -> NotificationAuthorization
    /// Shows iOS's permission alert if the app has not been decided yet. True when allowed.
    func requestAuthorization() async -> Bool
}

/// When the app asks iOS for notification permission, so SpringBoard's
/// "Find a correction for <name>?" can be delivered.
///
/// The app never shows the system alert by itself. On a launch where
/// permission is undecided and the setting is on, Settings shows a non-modal
/// card ("Get notified when new headphones connect", Allow / Not now); Allow
/// asks. Turning the setting on asks too, while undecided. Once iOS has an
/// answer the card is gone; a denial shows a note pointing to iOS Settings.
@MainActor
public final class NotificationPermissionModel: ObservableObject {
    /// nil until the first `refresh()`.
    @Published public private(set) var authorization: NotificationAuthorization?
    @Published public private(set) var cardDismissed: Bool

    private let authorizer: NotificationAuthorizing
    private let memory: NotificationCardMemory

    public init(authorizer: NotificationAuthorizing, memory: NotificationCardMemory) {
        self.authorizer = authorizer
        self.memory = memory
        self.cardDismissed = memory.cardDismissed
    }

    public func showsCard(offerEnabled: Bool) -> Bool {
        offerEnabled && authorization == .notDetermined && !cardDismissed
    }

    /// The offer is on but iOS will not deliver it.
    public func showsDeniedNote(offerEnabled: Bool) -> Bool {
        offerEnabled && authorization == .denied
    }

    /// Reads the status; never asks. Call when Settings appears or the app
    /// becomes active (the user may have changed it in iOS Settings).
    public func refresh() async {
        authorization = await authorizer.authorization()
    }

    /// The card's Allow.
    public func allow() async {
        await ask()
        dismissCard()
    }

    /// The card's Not now: remembered, so the card never returns. The setting
    /// itself stays as it is; turning it off and on later still asks.
    public func notNow() {
        dismissCard()
    }

    /// The Settings toggle changed (the model has already stored it).
    public func offerSettingChanged(_ on: Bool) async {
        guard on else { return }
        if authorization == nil { await refresh() }
        guard authorization == .notDetermined else { return }
        await ask()
    }

    private func ask() async {
        _ = await authorizer.requestAuthorization()
        await refresh()
    }

    private func dismissCard() {
        memory.cardDismissed = true
        cardDismissed = true
    }
}
