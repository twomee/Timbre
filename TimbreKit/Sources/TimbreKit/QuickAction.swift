import Foundation

/// The Home Screen quick actions on the app icon: the way to turn the EQ off
/// (or back on) without opening the app's UI, which replaced the Settings pane
/// as the safety net (docs/adr/0004). The raw value is the shortcut item's type.
public enum QuickAction: String, CaseIterable {
    case turnOff = "com.timbreeq.app.off"
    case turnOn = "com.timbreeq.app.on"

    /// The dynamic items, set from the running app. "Turn EQ off" is the
    /// static item in Info.plist (UIApplicationShortcutItems), on the icon from
    /// install on, even before the first launch; so this adds only "Turn EQ
    /// on", while the EQ is off. Re-sending "off" while it is off is harmless.
    public static func items(enabled: Bool) -> [QuickAction] {
        enabled ? [] : [.turnOn]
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

/// How a blocking publish ended.
public enum BlockingPublishResult: Equatable {
    case published
    case failed
    /// Still running when the bound passed; it goes on in the background.
    case timedOut
}

/// Publishes the current output's stored profile and waits for it, at most
/// `timeout` seconds. Safe to call on the main thread before any UI exists.
public protocol BlockingPublishing {
    func publishCurrentOutput(timeout: TimeInterval) -> BlockingPublishResult
}

/// A quick action on a cold launch: the app may be the thing that is broken,
/// so the action takes effect before the model or any view is built. It
/// writes `enabled` straight to the store, then publishes and waits a short,
/// bounded time, so a crash in the UI that follows cannot stop it. The model,
/// built afterwards, reads the saved state.
public enum ColdQuickAction {
    /// Long enough for an uncontended publish (a few ms), short enough to stay
    /// far inside the launch watchdog. A publish still waiting for the lock
    /// carries on in the background.
    public static let publishTimeout: TimeInterval = 0.5

    @discardableResult
    public static func apply(
        _ action: QuickAction, store: SettingsStoring, publisher: BlockingPublishing,
        timeout: TimeInterval = publishTimeout
    ) -> BlockingPublishResult {
        store.setMasterEnabled(action.enables)
        return publisher.publishCurrentOutput(timeout: timeout)
    }
}

/// Routes a shortcut item's type exactly once per use: a cold launch's to
/// `cold` (store and publish, before the model exists), one chosen while the
/// app runs to `warm` (the model).
///
/// UIKit could hand a cold launch's shortcut to two places: the app
/// delegate's `launchOptions` and the scene's connection options (a SwiftUI
/// app gets it in the scene). Whichever sees it first performs it; the first
/// scene connection then only consumes one the launch already performed, and
/// later connections are new uses.
@MainActor
public final class QuickActionDispatcher {
    private let cold: (QuickAction) -> Void
    private let warm: (QuickAction) -> Void
    private var launchPerformed: QuickAction?

    public init(
        cold: @escaping (QuickAction) -> Void, warm: @escaping (QuickAction) -> Void
    ) {
        self.cold = cold
        self.warm = warm
    }

    /// `application(_:didFinishLaunchingWithOptions:)`. True when it was
    /// handled; the delegate then returns false so UIKit does not deliver it again.
    public func handleLaunch(type: String?) -> Bool {
        guard let action = Self.action(type) else { return false }
        launchPerformed = action
        cold(action)
        return true
    }

    /// The scene's connection options. True when it was handled, here or
    /// already at launch.
    public func handleSceneConnection(type: String?) -> Bool {
        let echoed = launchPerformed
        launchPerformed = nil  // only the first connection can echo the launch
        guard let action = Self.action(type) else { return false }
        if echoed == action { return true }
        cold(action)
        return true
    }

    /// `windowScene(_:performActionFor:completionHandler:)`: the app was running.
    public func handleWhileRunning(type: String?) -> Bool {
        guard let action = Self.action(type) else { return false }
        warm(action)
        return true
    }

    private static func action(_ type: String?) -> QuickAction? {
        type.flatMap(QuickAction.init(rawValue:))
    }
}
