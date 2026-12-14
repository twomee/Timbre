import UIKit

/// Runs each check inside a background task, so an app sent to the
/// background mid-check is not suspended while it holds the cross-process
/// check lock (another asker would then get "Another check is running" until the
/// app resumes). A check takes at most ~300 ms, well inside the grace period;
/// if the system expires the task anyway, the lock is released and the task
/// ended at once.
final class BackgroundStatusClient: StatusChecking {
    private let wrapped: StatusChecking

    init(wrapping wrapped: StatusChecking) {
        self.wrapped = wrapped
    }

    func check() async -> StatusCheckResult {
        let task = await MainActor.run { BackgroundTask.begin() }
        let result = await wrapped.check()
        await MainActor.run { task.end() }
        return result
    }
}

/// One UIKit background task, ended exactly once: by the check, or by the
/// expiration handler (which also releases the check lock). Main thread only.
@MainActor
private final class BackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    static func begin() -> BackgroundTask {
        let task = BackgroundTask()
        task.identifier = UIApplication.shared.beginBackgroundTask(withName: "Check my setup") {
            // UIKit calls this on the main thread.
            MainActor.assumeIsolated {
                TMBStatusProbe.releaseCheckLock()
                task.end()
            }
        }
        return task
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
