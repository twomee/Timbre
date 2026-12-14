import Foundation

/// The Home Screen quick actions on the app icon: the way to turn the EQ off
/// (or back on) without opening the app's UI, which replaced the Settings pane
/// as the safety net (docs/adr/0004). The raw value is the shortcut item's type.
public enum QuickAction: String, CaseIterable {
    case turnOff = "com.timbreeq.app.off"
    case turnOn = "com.timbreeq.app.on"

    /// The one action that makes sense for the master switch: off while the
    /// EQ is on, on while it is off.
    public static func items(enabled: Bool) -> [QuickAction] {
        enabled ? [.turnOff] : [.turnOn]
    }

    /// The master switch value the action writes.
    public var enables: Bool { self == .turnOn }

    public var title: String {
        switch self {
        case .turnOff: return "Turn EQ off"
        case .turnOn: return "Turn EQ on"
        }
    }

    /// An SF Symbol name.
    public var systemImage: String {
        switch self {
        case .turnOff: return "speaker.slash.fill"
        case .turnOn: return "speaker.wave.2.fill"
        }
    }
}

/// Routes a shortcut item's type to `perform` exactly once per use.
///
/// UIKit can hand a cold launch's shortcut to two places: the app delegate's
/// `launchOptions` and the scene's `connectionOptions` (a SwiftUI app gets it
/// in the scene). Whichever sees it first performs it; the scene connection
/// then only consumes one the launch already performed. A shortcut used while
/// the app is running arrives once, through the scene, and always runs.
@MainActor
public final class QuickActionDispatcher {
    private let perform: (QuickAction) -> Void
    private var launchPerformed: QuickAction?

    public init(perform: @escaping (QuickAction) -> Void) {
        self.perform = perform
    }

    /// `application(_:didFinishLaunchingWithOptions:)`. True when it was
    /// handled; the delegate then returns false so UIKit does not deliver it again.
    public func handleLaunch(type: String?) -> Bool {
        guard let action = type.flatMap(QuickAction.init(rawValue:)) else { return false }
        launchPerformed = action
        perform(action)
        return true
    }

    /// The scene's connection options on a cold launch. True when it was
    /// handled, here or already at launch.
    public func handleSceneConnection(type: String?) -> Bool {
        guard let action = type.flatMap(QuickAction.init(rawValue:)) else { return false }
        if launchPerformed == action {
            launchPerformed = nil
            return true
        }
        perform(action)
        return true
    }

    /// `windowScene(_:performActionFor:completionHandler:)`: the app was running.
    public func handleWhileRunning(type: String?) -> Bool {
        guard let action = type.flatMap(QuickAction.init(rawValue:)) else { return false }
        perform(action)
        return true
    }
}
