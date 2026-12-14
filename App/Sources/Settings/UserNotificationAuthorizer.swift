import UserNotifications
import os

/// The app's notification permission, from iOS. Asked for only through
/// `NotificationPermissionModel` (the card's Allow, or turning the new-device
/// setting on); SpringBoard checks the same permission before it posts.
final class UserNotificationAuthorizer: NotificationAuthorizing {
    private static let log = Logger(subsystem: "com.timbreeq", category: "notifications")

    func authorization() async -> NotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        @unknown default: return .denied
        }
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [
                .alert, .sound,
            ])
        } catch {
            Self.log.error(
                "notification permission request failed: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }
    }
}
