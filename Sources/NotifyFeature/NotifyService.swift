import Foundation
import ShimsCore

/// notify-send's notifications in Notification Center.
///
/// macOS draws the icon of the app that sends a notification and lets nobody
/// change it. So the app has a small sender app inside for every icon, and this
/// service decides which one shows what.
public final class NotifyService: ShimService {
    public let name = "notify"
    private let server: SocketServer
    /// The app itself, for everything without a sender of its own.
    private let app: NotificationSender
    private let findSender: (String) -> NotificationSender?
    /// The name of the icon that the app itself has.
    static let ownIcon = "nix-mascot-default"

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
    /// Senders by icon name, once used.
    private var senders: [String: NotificationSender] = [:]
    /// Who shows an ID, if not the app. Outlives `shown`: only the sender itself
    /// can remove what stayed in Notification Center when another one replaces it.
    private var owners: [String: NotificationSender] = [:]

    public convenience init(server: SocketServer) {
        self.init(server: server, app: LocalSender(asksForPermission: true)) { SenderProcess(icon: $0) }
    }

    init(server: SocketServer, app: NotificationSender, findSender: @escaping (String) -> NotificationSender?) {
        self.server = server
        self.app = app
        self.findSender = findSender
    }

    public func start() {
        listen(to: app)
        app.start()
    }

    public func stop() {
        // Nobody would hear their buttons
        for id in shown.filter({ $0.value.request.isRemovedOnExpiry }).keys { owner(of: id).remove(id) }
        senders.values.forEach { $0.stop() }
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
                restIdleSenders()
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
        let id = request.id
        await settle(id)
        queued[id]? -= 1
        if queued[id] == 0 { queued[id] = nil }

        if queued[id] != nil {
            // The next one in line would replace it at once
            server.send(["status": "delivered"], to: client, close: !request.waits)
            if waiting.remove(client) != nil { server.send(["status": "closed"], to: client, close: true) }
            return
        }

        finish(id)
        shown[id] = Shown(request: request, client: request.waits ? client : nil)
        let previous = owner(of: id)
        let current: NotificationSender
        do {
            added[id] = .now
            current = try await send(request)
        } catch {
            shown[id] = nil
            return refuse(client, error.localizedDescription)
        }
        owners[id] = current === app ? nil : current
        // After the new one, so that there is no gap between them
        if previous !== current { previous.remove(id) }
        server.send(["status": "delivered"], to: client, close: !request.waits)

        if request.waits, !waiting.contains(client) {
            // Disconnected while macOS was busy
            await settle(id)
            finish(id)
            return current.remove(id)
        }
        guard let lifetime = request.lifetime else { return }
        shown[id]?.expiry = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(lifetime))) != nil else { return }
            self?.finish(id, remove: request.isRemovedOnExpiry)
        }
    }

    /// Shows it with the sender for its icon, or else with the app and a picture.
    private func send(_ request: NotifyRequest) async throws -> NotificationSender {
        var plain = request
        plain.image = nil
        // Without an answer it is not allowed (yet), or broken
        if let icon = request.icon, let sender = sender(for: icon), (try? await sender.show(plain)) != nil {
            return sender
        }
        try await app.show(request.icon == Self.ownIcon ? plain : request)
        return app
    }

    private func sender(for icon: String) -> NotificationSender? {
        if let known = senders[icon] { return known }
        guard let found = findSender(icon) else { return nil }
        senders[icon] = found
        listen(to: found)
        return found
    }

    private func owner(of id: String) -> NotificationSender { owners[id] ?? app }

    private func listen(to sender: NotificationSender) {
        sender.onAnswer = { [weak self, weak sender] id, action in
            guard let self, let sender, owner(of: id) === sender else { return }
            finish(id, action: shown[id]?.request.answer(to: action))
        }
        sender.onFailure = { [weak self, weak sender] in
            guard let self, let sender else { return }
            // Nobody hears their buttons anymore
            for (id, entry) in shown where entry.client != nil && owner(of: id) === sender { finish(id) }
        }
    }

    /// Lets senders quit that show nothing with an answer or an end to come.
    private func restIdleSenders() {
        let busy = shown.filter { $0.value.client != nil || $0.value.expiry != nil }.keys.map(owner(of:))
        for sender in senders.values where !busy.contains(where: { $0 === sender }) { sender.rest() }
    }

    /// Waits until macOS lists the notification that `id` is about to replace.
    /// It works on a new one for about 0.1 s, and a replacement that arrives
    /// meanwhile makes it drop both.
    private func settle(_ id: String) async {
        added = added.filter { $0.value.duration(to: .now) < .seconds(1) }
        while let time = added[id], time.duration(to: .now) < .seconds(1) {
            if await owner(of: id).delivered().contains(id) { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Forgets a notification and tells its client how it ended.
    private func finish(_ id: String, action: String? = nil, remove: Bool = false) {
        guard let ended = shown.removeValue(forKey: id) else { return }
        ended.expiry?.cancel()
        if remove { owner(of: id).remove(id) }
        restIdleSenders()
        guard let client = ended.client, waiting.remove(client) != nil else { return }
        var reply: Message = ["status": "closed"]
        if let action { reply["action"] = action }
        server.send(reply, to: client, close: true)
    }

    private func sendStatus(to client: ClientID) async {
        var delivered = await app.delivered()
        // Asked only if they may have something, which would start them
        for sender in senders.values where owners.values.contains(where: { $0 === sender }) {
            delivered += await sender.delivered()
        }
        restIdleSenders()
        server.send(
            [
                "status": "ok", "permission": await app.permission(), "waiting": waiting.count,
                "delivered": delivered.compactMap(Int.init),
            ],
            to: client,
            close: true
        )
    }
}
