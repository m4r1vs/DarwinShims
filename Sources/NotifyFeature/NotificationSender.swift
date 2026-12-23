import CoreServices
import Foundation
import ShimsCore
import UserNotifications

/// An app that shows notifications under its own icon: this one, or a sender in it.
protocol NotificationSender: AnyObject {
    /// Gets the notification's ID and macOS's name of the action.
    var onAnswer: ((String, String) -> Void)? { get set }
    /// It broke down, so answers to what it shows are lost.
    var onFailure: (() -> Void)? { get set }

    func start()
    func stop()
    /// Nothing needs it for now.
    func rest()
    func show(_ request: NotifyRequest) async throws
    func remove(_ id: String)
    func delivered() async -> [String]
    func permission() async -> String
}

struct SenderError: LocalizedError {
    var errorDescription: String?
}

/// Shows notifications as the app that this code runs in.
final class LocalSender: NSObject, NotificationSender {
    var onAnswer: ((String, String) -> Void)?
    var onFailure: (() -> Void)?
    private let asksForPermission: Bool
    private var categories: Set<UNNotificationCategory> = []
    private var center: UNUserNotificationCenter { .current() }

    init(asksForPermission: Bool) {
        self.asksForPermission = asksForPermission
    }

    func start() {
        // macOS refuses notifications from an app that LaunchServices does not
        // know, which is the case for a new store path started by launchd
        LSRegisterURL(Bundle.main.bundleURL as CFURL, false)
        center.delegate = self
    }

    func stop() {}
    func rest() {}

    func show(_ request: NotifyRequest) async throws {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            if asksForPermission {
                // Not awaited: the user may take minutes, the caller has a fallback
                Task { _ = try? await center.requestAuthorization(options: .alert) }
            }
            throw SenderError(errorDescription: "Allow notifications for \"\(ShimPaths.appName)\" first")
        case .denied:
            throw SenderError(errorDescription: "Notifications are switched off for \"\(ShimPaths.appName)\"")
        default: break
        }

        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.threadIdentifier = request.group
        if let image = request.image {
            // Without the picture it is still worth showing
            content.attachments = [try? UNNotificationAttachment(identifier: "", url: URL(fileURLWithPath: image))]
                .compactMap { $0 }
        }
        if let category = request.category {
            content.categoryIdentifier = category.identifier
            if categories.insert(category).inserted {
                center.setNotificationCategories(categories)
                // Registering is asynchronous; reading them back waits for it
                _ = await center.notificationCategories()
            }
        }
        try await center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: nil))
    }

    func remove(_ id: String) {
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    func delivered() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func permission() async -> String {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: "not-determined"
        case .denied: "denied"
        default: "granted"
        }
    }
}

extension LocalSender: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.onAnswer?(id, action) }
        }
        completionHandler()
    }

    /// Without it macOS hides the banner while our own picker is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}
