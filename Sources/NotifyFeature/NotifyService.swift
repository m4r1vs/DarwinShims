import CoreServices
import Foundation
import ShimsCore
import UserNotifications

/// notify-send's notifications in Notification Center.
public final class NotifyService: NSObject, ShimService {
    public let name = "notify"
    private let server: SocketServer
    private var center: UNUserNotificationCenter { .current() }

    private struct Shown {
        var request: NotifyRequest
        /// Set while a client waits for the answer.
        var client: ClientID?
        var expiry: Task<Void, Never>?
    }

    /// By notification ID, until it is answered, replaced or expired.
    private var shown: [String: Shown] = [:]
    /// Clients that want an answer and are still connected.
    private var waiting: Set<ClientID> = []
    /// Requests run one after the other, so the last of two with one ID wins.
    private var last: Task<Void, Never>?
    /// How many requests for an ID are in line.
    private var queued: [String: Int] = [:]
    /// When an ID was last handed to macOS, for `settle`.
    private var added: [String: ContinuousClock.Instant] = [:]

    public init(server: SocketServer) {
        self.server = server
    }

    public func start() {
        // macOS refuses notifications from an app that LaunchServices does not
        // know, which is the case for a new store path started by launchd
        LSRegisterURL(Bundle.main.bundleURL as CFURL, false)
        center.delegate = self
    }

    public func stop() {
        // Nobody would hear their buttons
        let orphans = shown.filter { $0.value.request.isRemovedOnExpiry }.map(\.key)
        if !orphans.isEmpty { center.removeDeliveredNotifications(withIdentifiers: orphans) }
    }

    public func handle(_ message: Message, from client: ClientID) {
        switch message["command"] as? String {
        case "show":
            guard let request = NotifyRequest(message) else { return refuse(client, "Missing id or title") }
            if request.waits { waiting.insert(client) }
            queued[request.id, default: 0] += 1
            last = Task { [previous = last] in
                await previous?.value
                await show(request, for: client)
            }
        case "status":
            Task { await sendStatus(to: client) }
        default:
            refuse(client, "Unknown command")
        }
    }

    public func clientDisconnected(_ client: ClientID) {
        waiting.remove(client)
        guard let id = shown.first(where: { $0.value.client == client })?.key else { return }
        // Whoever asked was stopped
        finish(id, remove: true)
    }

    private func refuse(_ client: ClientID, _ reason: String) {
        waiting.remove(client)
        server.send(["status": "error", "message": reason], to: client, close: true)
    }

    private func show(_ request: NotifyRequest, for client: ClientID) async {
        let allowed = await permission()
        await settle(request.id)
        queued[request.id]? -= 1
        if queued[request.id] == 0 { queued[request.id] = nil }

        switch allowed {
        case .notDetermined:
            // Not awaited: the user may take minutes, the caller has a fallback
            Task { _ = try? await center.requestAuthorization(options: .alert) }
            return refuse(client, "Allow notifications for \"\(ShimPaths.appName)\" first")
        case .denied:
            return refuse(client, "Notifications are switched off for \"\(ShimPaths.appName)\"")
        default: break
        }

        if queued[request.id] != nil {
            // The next one in line would replace it at once
            server.send(["status": "delivered"], to: client, close: !request.waits)
            if waiting.remove(client) != nil { server.send(["status": "closed"], to: client, close: true) }
            return
        }

        finish(request.id)
        shown[request.id] = Shown(request: request, client: request.waits ? client : nil)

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
            center.setNotificationCategories(Set(shown.values.compactMap(\.request.category)))
            // Registering is asynchronous; reading them back waits for it
            _ = await center.notificationCategories()
        }

        do {
            added[request.id] = .now
            try await center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: nil))
        } catch {
            shown[request.id] = nil
            return refuse(client, error.localizedDescription)
        }
        server.send(["status": "delivered"], to: client, close: !request.waits)

        if request.waits, !waiting.contains(client) {
            // Disconnected while macOS was busy
            return finish(request.id, remove: true)
        }
        guard let lifetime = request.lifetime else { return }
        shown[request.id]?.expiry = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(lifetime))) != nil else { return }
            self?.finish(request.id, remove: request.isRemovedOnExpiry)
        }
    }

    /// Waits until macOS lists the notification that `id` is about to replace.
    /// It works on a new one for about 0.1 s, and a replacement that arrives
    /// meanwhile makes it drop both.
    private func settle(_ id: String) async {
        added = added.filter { $0.value.duration(to: .now) < .seconds(1) }
        while let time = added[id], time.duration(to: .now) < .seconds(1) {
            if await center.deliveredNotifications().contains(where: { $0.request.identifier == id }) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Forgets a notification and tells its client how it ended.
    private func finish(_ id: String, action: String? = nil, remove: Bool = false) {
        guard let ended = shown.removeValue(forKey: id) else { return }
        ended.expiry?.cancel()
        if remove { center.removeDeliveredNotifications(withIdentifiers: [id]) }
        guard let client = ended.client, waiting.remove(client) != nil else { return }
        var reply: Message = ["status": "closed"]
        if let action { reply["action"] = action }
        server.send(reply, to: client, close: true)
    }

    private func permission() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    private func sendStatus(to client: ClientID) async {
        let permission = switch await permission() {
        case .notDetermined: "not-determined"
        case .denied: "denied"
        default: "granted"
        }
        let delivered = await center.deliveredNotifications().compactMap { Int($0.request.identifier) }
        server.send(
            ["status": "ok", "permission": permission, "waiting": waiting.count, "delivered": delivered],
            to: client,
            close: true
        )
    }
}

extension NotifyService: UNUserNotificationCenterDelegate {
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.finish(id, action: self.shown[id]?.request.answer(to: action))
            }
        }
        completionHandler()
    }

    /// Without it macOS hides the banner while our own picker is open.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}
