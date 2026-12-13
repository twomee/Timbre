import Foundation

/// Where a gesture is: starting, still moving, or released. Single-shot
/// edits (a tap, a menu choice) use `.ended`.
public enum GesturePhase: Equatable {
    case began
    case changed
    case ended
}

/// Monotonic time in seconds. Injected so tests never sleep.
public protocol ThrottleClock {
    func now() -> TimeInterval
}

/// A scheduled action that can be called off.
public protocol ScheduledWork {
    func cancel()
}

/// Runs an action later, on the queue the throttle is used from.
public protocol ThrottleScheduler {
    func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> ScheduledWork
}

/// Rate-limits publishing while a gesture is live: at most one publish per
/// `interval` (30 per second), with a trailing publish so the last value
/// always goes out. `.ended` publishes at once and cancels the trailing one.
///
/// The action reads the current state when it runs, so a trailing publish
/// sends the latest stored value, not the one of the call that scheduled it.
/// Not thread-safe: call it, and let the scheduler fire, on one queue (the main one).
public final class PublishThrottle {
    public static let interval: TimeInterval = 0.033

    private let clock: ThrottleClock
    private let scheduler: ThrottleScheduler
    private let action: () -> Void
    private var lastPublish: TimeInterval?
    private var trailing: ScheduledWork?

    public init(clock: ThrottleClock, scheduler: ThrottleScheduler, action: @escaping () -> Void) {
        self.clock = clock
        self.scheduler = scheduler
        self.action = action
    }

    public func request(_ phase: GesturePhase) {
        switch phase {
        case .ended:
            trailing?.cancel()
            trailing = nil
            publish()
        case .began, .changed:
            guard trailing == nil else { return }  // the trailing publish will carry this change
            let now = clock.now()
            let wait = lastPublish.map { $0 + Self.interval - now } ?? 0
            if wait <= 0 {
                publish()
            } else {
                trailing = scheduler.schedule(after: wait) { [weak self] in
                    self?.trailing = nil
                    self?.publish()
                }
            }
        }
    }

    private func publish() {
        lastPublish = clock.now()
        action()
    }
}
