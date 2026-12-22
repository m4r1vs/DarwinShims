import Foundation

/// A feature of the resident app. Services do not know each other; the router
/// hands each one the messages whose `service` field holds its name.
@MainActor
public protocol ShimService: AnyObject {
    var name: String { get }
    func start()
    func stop()
    func handle(_ message: Message, from client: ClientID)
    func clientDisconnected(_ client: ClientID)
}

public extension ShimService {
    func clientDisconnected(_ client: ClientID) {}
}

/// Connects the socket server to the services, on the main thread and in order.
@MainActor
public final class ServiceRouter {
    private let server: SocketServer
    private let services: [ShimService]

    public init(server: SocketServer, services: [ShimService]) {
        self.server = server
        self.services = services
    }

    @discardableResult
    public func start() -> Bool {
        services.forEach { $0.start() }
        server.onMessage = { [weak self] message, client in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.route(message, from: client) } }
        }
        server.onDisconnect = { [weak self] client in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.services.forEach { $0.clientDisconnected(client) } }
            }
        }
        return server.start()
    }

    public func stop() {
        services.forEach { $0.stop() }
        server.stop()
    }

    private func route(_ message: Message, from client: ClientID) {
        let name = message["service"] as? String ?? ""
        guard let service = services.first(where: { $0.name == name }) else {
            server.send(["status": "error", "message": "Unknown service: \(name)"], to: client, close: true)
            return
        }
        service.handle(message, from: client)
    }
}
