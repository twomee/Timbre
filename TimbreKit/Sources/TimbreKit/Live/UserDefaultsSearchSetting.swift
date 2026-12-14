import Foundation

/// The live "AutoEq search" switch: app-local, in `UserDefaults.standard`
/// (never the shared domain the tweak reads), on unless turned off.
public final class UserDefaultsSearchSetting: AutoEqSearchSetting {
    public static let key = "autoEqSearchEnabled"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var isEnabled: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}
