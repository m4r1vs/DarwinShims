import Foundation
import Testing
@testable import ShimsCore

/// A real server and real clients on a socket of their own.
@Suite(.serialized) struct SocketTests {
    @MainActor private final class Echo: ShimService {
        let name = "echo"
        let server: SocketServer
        var disconnected = 0
        init(server: SocketServer) { self.server = server }
        func start() {}
        func stop() {}
        func handle(_ message: Message, from client: ClientID) { server.send(message, to: client, close: true) }
        func clientDisconnected(_ client: ClientID) { disconnected += 1 }
    }

    @MainActor private func withServer(_ body: (String, Echo) async throws -> Void) async throws {
        let path = "/tmp/shims-\(UUID().uuidString.prefix(8)).sock"
        let server = SocketServer(path: path)
        let echo = Echo(server: server)
        let router = ServiceRouter(server: server, services: [echo])
        router.start()
        defer { router.stop() }
        try await body(path, echo)
    }

    private func ask(_ path: String, _ message: [String: String]) async -> [String: String]? {
        await Task.detached {
            guard let client = SocketClient(path: path) else { return nil }
            defer { client.close() }
            guard client.send(message) else { return nil }
            return client.receive() as? [String: String]
        }.value
    }

    @Test @MainActor func routesByService() async throws {
        try await withServer { path, _ in
            #expect(await ask(path, ["service": "echo", "text": "hi"])?["text"] == "hi")
            #expect(await ask(path, ["service": "nope"])?["status"] == "error")
            #expect(await ask(path, ["text": "hi"])?["status"] == "error")
        }
    }

    /// The old servers closed a descriptor before its source was cancelled, so
    /// a client that got the same number could be dropped.
    @Test @MainActor func answersEveryClientWhenDescriptorsAreReused() async throws {
        try await withServer { path, _ in
            let answered = await withTaskGroup(of: Bool.self) { group in
                for number in 0..<300 {
                    group.addTask { await ask(path, ["service": "echo", "n": "\(number)"])?["n"] == "\(number)" }
                }
                return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
            }
            #expect(answered == 300)
        }
    }

    @Test @MainActor func removesItsSocket() async throws {
        var used = ""
        try await withServer { path, _ in
            used = path
            #expect(FileManager.default.fileExists(atPath: path))
        }
        #expect(!FileManager.default.fileExists(atPath: used))
    }
}
