import Foundation
import ShimsCore
import UserNotifications

/// One notification as the CLI sends it. See docs/protocol.md.
nonisolated struct NotifyRequest: Codable, Equatable {
    nonisolated struct Action: Codable, Equatable {
        var id: String
        var label: String
    }

    var id: String
    var title: String
    var body: String
    var group: String
    /// Name of the icon; a sender app of that name shows the notification.
    var icon: String?
    /// Picture on the right, for an icon that has no sender.
    var image: String?
    /// nil if it never expires.
    var lifetime: TimeInterval?
    var isTransient: Bool
    var waits: Bool
    var actions: [Action]

    init?(_ message: Message) {
        guard let id = message["id"] as? Int, let title = message["title"] as? String, !title.isEmpty else { return nil }
        self.id = String(id)
        self.title = title
        body = message["body"] as? String ?? ""
        group = message["group"] as? String ?? ""
        icon = message["icon"] as? String
        image = message["image"] as? String
        let milliseconds = message["expire_ms"] as? Int ?? 0
        lifetime = milliseconds > 0 ? Double(milliseconds) / 1_000 : nil
        isTransient = message["transient"] as? Bool ?? false
        waits = message["wait"] as? Bool ?? false
        actions = (message["actions"] as? [[String: String]] ?? []).compactMap {
            guard let id = $0["id"], let label = $0["label"] else { return nil }
            return Action(id: id, label: label)
        }
    }

    /// Whether it leaves Notification Center when its time is up. The others
    /// stay as history; a button that nobody waits for anymore would be dead.
    var isRemovedOnExpiry: Bool { isTransient || !actions.isEmpty }

    /// macOS takes buttons only from a category registered before. The name says
    /// what is in it, so equal sets of buttons share one.
    var category: UNNotificationCategory? {
        guard waits else { return nil }
        // "default" is the click on the notification itself, as on Linux
        let buttons = actions.filter { $0.id != "default" }
        return UNNotificationCategory(
            identifier: "wait" + buttons.map { "\u{1F}\($0.id)\u{1E}\($0.label)" }.joined(),
            actions: buttons.map { UNNotificationAction(identifier: $0.id, title: $0.label) },
            intentIdentifiers: [],
            // Without it nobody learns that the notification was dismissed
            options: .customDismissAction
        )
    }

    /// What to print for a response from macOS; nil for a dismissal or a plain click.
    func answer(to actionIdentifier: String) -> String? {
        let id = actionIdentifier == UNNotificationDefaultActionIdentifier ? "default" : actionIdentifier
        return actions.contains { $0.id == id } ? id : nil
    }
}
