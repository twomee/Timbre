import Foundation

/// The live app-local memory of the new-device prompt, in
/// `UserDefaults.standard` (never the shared domain the tweak reads): which
/// outputs' banners were closed, and the permission card's "Not now".
public final class UserDefaultsNewDevicePrompt: NewDeviceBannerDismissals, NotificationCardMemory {
    public static let dismissedKey = "newDeviceBannerDismissed"
    public static let cardKey = "notificationCardDismissed"
    /// Device ids kept, newest last; the oldest are dropped past this, so the
    /// array (read on every EQ redraw) cannot grow without bound.
    public static let maxDismissed = 200

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func isDismissed(deviceId: String) -> Bool {
        stored.contains(deviceId)
    }

    public func dismiss(deviceId: String) {
        guard !deviceId.isEmpty else { return }
        var ids = stored.filter { $0 != deviceId }
        ids.append(deviceId)
        defaults.set(Array(ids.suffix(Self.maxDismissed)), forKey: Self.dismissedKey)
    }

    public var cardDismissed: Bool {
        get { defaults.object(forKey: Self.cardKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Self.cardKey) }
    }

    /// A wrong type reads as nothing dismissed.
    private var stored: [String] {
        defaults.array(forKey: Self.dismissedKey)?.compactMap { $0 as? String } ?? []
    }
}
