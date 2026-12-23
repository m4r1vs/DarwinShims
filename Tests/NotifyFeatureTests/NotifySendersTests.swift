import Foundation
import ShimsCore
import Testing
@testable import NotifyFeature

private final class FakeSender: NotificationSender {
    var onAnswer: ((String, String) -> Void)?
    var onFailure: (() -> Void)?
    var isAllowed = true
    var beforeShowing: () async -> Void = {}
    var ids: [String] = []
    var requests: [NotifyRequest] = []
    var rests = 0

    func start() {}
    func stop() {}
    func rest() { rests += 1 }
    func show(_ request: NotifyRequest) async throws {
        await beforeShowing()
        guard isAllowed else { throw SenderError(errorDescription: "Not allowed") }
        requests.append(request)
        ids.append(request.id)
    }
    func remove(_ id: String) { ids.removeAll { $0 == id } }
    func delivered() async -> [String] { ids }
    func permission() async -> String { "granted" }
}

/// Which app shows what, without Notification Center.
@Suite struct NotifySendersTests {
    private let app = FakeSender()
    private let turbo = FakeSender()
    private let sleepy = FakeSender()
    private let service: NotifyService

    init() {
        let known = ["turbo": turbo, "sleepy": sleepy]
        service = NotifyService(server: SocketServer(path: "/nowhere"), app: app) { known[$0] }
        service.start()
    }

    private func show(_ id: Int, icon: String? = nil, _ extra: Message = [:], client: ClientID = 1) {
        var message: Message = ["command": "show", "id": id, "title": "Hi", "image": "/a.png"]
        message["icon"] = icon
        service.handle(message.merging(extra) { $1 }, from: client)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test func iconsChooseTheSender() async throws {
        show(1, icon: "turbo")
        show(2, icon: "unknown")
        show(3)
        show(4, icon: NotifyService.ownIcon)
        #expect(await eventually { app.ids == ["2", "3", "4"] })
        #expect(turbo.ids == ["1"])
        // The icon says it all, a picture would repeat it
        #expect(turbo.requests[0].image == nil)
        #expect(app.requests.map(\.image) == ["/a.png", "/a.png", nil])
    }

    @Test func withoutPermissionTheAppShowsIt() async {
        turbo.isAllowed = false
        show(1, icon: "turbo")
        #expect(await eventually { app.ids == ["1"] })
        #expect(app.requests[0].image == "/a.png")
    }

    @Test func replacingAcrossSenders() async {
        // It never expires, so nothing but the replacement removes it
        show(1, icon: "turbo")
        #expect(await eventually { turbo.ids == ["1"] })
        show(1, icon: "sleepy")
        #expect(await eventually { sleepy.ids == ["1"] && turbo.ids.isEmpty })
        show(1)
        #expect(await eventually { app.ids == ["1"] && sleepy.ids.isEmpty })
        show(1, icon: "turbo")
        #expect(await eventually { turbo.ids == ["1"] && app.ids.isEmpty })
    }

    @Test func replacingWhatStayedInNotificationCenter() async {
        show(1, icon: "turbo", ["expire_ms": 20])
        #expect(await eventually { turbo.rests > 0 })
        #expect(turbo.ids == ["1"])
        show(1, icon: "sleepy")
        #expect(await eventually { sleepy.ids == ["1"] && turbo.ids.isEmpty })
    }

    @Test func transientOnesExpire() async {
        show(1, icon: "turbo", ["expire_ms": 50, "transient": true])
        #expect(await eventually { !turbo.requests.isEmpty && turbo.ids.isEmpty })
    }

    @Test func aStoppedClientTakesItAlong() async {
        show(1, icon: "turbo", ["wait": true], client: 7)
        #expect(await eventually { turbo.ids == ["1"] })
        service.clientDisconnected(7)
        #expect(turbo.ids.isEmpty)

        // Also while the sender still works on it
        turbo.beforeShowing = { [service] in service.clientDisconnected(8) }
        show(2, icon: "turbo", ["wait": true], client: 8)
        #expect(await eventually { turbo.requests.count == 2 && turbo.ids.isEmpty })
    }

    @Test func sendersRestOnlyWhenNobodyNeedsThem() async {
        show(1, icon: "turbo", ["wait": true], client: 7)
        #expect(await eventually { turbo.ids == ["1"] })
        show(2)
        #expect(await eventually { app.ids == ["2"] })
        #expect(turbo.rests == 0)
        turbo.onAnswer?("1", "x")
        #expect(turbo.rests == 1)
    }

    @Test func findingTheProgram() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("app-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let program = root.appendingPathComponent("Contents/Helpers/turbo.app/Contents/MacOS/NotifySender")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        #expect(SenderProcess.executable(for: "turbo", in: root)?.path == program.path)
        for icon in ["", "sleepy", "../Helpers/turbo", "."] {
            #expect(SenderProcess.executable(for: icon, in: root) == nil)
        }
    }
}

/// The pipe to a sender, with shell scripts in its place.
@Suite struct SenderProcessTests {
    private let request = NotifyRequest(["id": 7, "title": "Hi\nthere", "icon": "turbo"])!

    private func withSender(_ script: String, _ body: (SenderProcess) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sender-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        try await body(SenderProcess(executable: file))
    }

    @Test func messages() throws {
        for command in [SenderPipe.Command.show(request), .remove("7"), .delivered] {
            let call = SenderPipe.Call(number: 1, command: command)
            let line = SenderPipe.line(call)
            #expect(line.filter { $0 == UInt8(ascii: "\n") }.count == 1)
            #expect(try JSONDecoder().decode(SenderPipe.Call.self, from: line) == call)
        }
    }

    @Test func answers() async throws {
        let shown = String(decoding: SenderPipe.line(SenderPipe.Event.shown(number: 1, error: nil)), as: UTF8.self)
        let answered = String(decoding: SenderPipe.line(SenderPipe.Event.answered(id: "7", action: "a")), as: UTF8.self)
        try await withSender("read -r line\nprintf '%s' '\(answered)\(shown)'\ncat >/dev/null") { sender in
            var answers: [String] = []
            sender.onAnswer = { answers += [$0, $1] }
            try await sender.show(request)
            #expect(answers == ["7", "a"])
            sender.stop()
        }
    }

    @Test(arguments: ["exit 1", "read -r line", "exec sleep 20"])
    func brokenOnes(_ script: String) async throws {
        try await withSender(script) { sender in
            var failures = 0
            sender.onFailure = { failures += 1 }
            await #expect(throws: SenderError.self) { try await sender.show(request) }
            #expect(failures == 1)
        }
    }

    @Test func missingOne() async {
        let sender = SenderProcess(executable: URL(fileURLWithPath: "/nowhere"))
        await #expect(throws: SenderError.self) { try await sender.show(request) }
    }
}
