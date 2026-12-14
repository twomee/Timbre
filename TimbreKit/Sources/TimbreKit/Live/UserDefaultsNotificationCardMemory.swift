import Foundation

/// The live memory of the Settings permission card's "Not now", in
/// `UserDefaults.standard` (never the shared domain the tweak reads).
public final class UserDefaultsNotificationCardMemory: NotificationCardMemory {
    public static let cardKey = "notificationCardDismissed"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var cardDismissed: Bool {
        get { defaults.object(forKey: Self.cardKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Self.cardKey) }
    }
}
