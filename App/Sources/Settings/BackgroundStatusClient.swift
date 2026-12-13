import UIKit

/// Runs each check inside a background task, so an app sent to the
/// background mid-check is not suspended while it holds the cross-process
/// check lock (the pane would then say "Another check is running" until the
/// app resumes). A check takes at most ~300 ms, well inside the grace period.
final class BackgroundStatusClient: StatusChecking {
    private let wrapped: StatusChecking

    init(wrapping wrapped: StatusChecking) {
        self.wrapped = wrapped
    }

    func check() async -> StatusCheckResult {
        let task = await MainActor.run {
            UIApplication.shared.beginBackgroundTask(withName: "Check my setup")
        }
        let result = await wrapped.check()
        if task != .invalid {
            await MainActor.run { UIApplication.shared.endBackgroundTask(task) }
        }
        return result
    }
}
