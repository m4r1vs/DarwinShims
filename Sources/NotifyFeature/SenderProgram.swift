import AppKit

/// The program in every sender app. They differ in icon and bundle ID only.
public enum SenderProgram {
    public static func run() -> Never {
        let sender = LocalSender(asksForPermission: false)
        sender.start()
        NSApplication.shared.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains(SenderPipe.argument) {
            serve(sender)
        } else {
            // macOS opened it for a click on an old notification. Nobody waits
            // for the answer; macOS only wants to hand it over.
            sender.onAnswer = { _, _ in exit(0) }
            Task {
                try? await Task.sleep(for: .seconds(3))
                exit(0)
            }
        }
        NSApplication.shared.run()
        exit(0)
    }

    private static func serve(_ sender: LocalSender) {
        // The app may quit first
        signal(SIGPIPE, SIG_IGN)
        sender.onAnswer = { write(.answered(id: $0, action: $1)) }
        let (calls, input) = AsyncStream.makeStream(of: SenderPipe.Call.self)
        SenderPipe.read(.standardInput, as: SenderPipe.Call.self) { call in
            if let call { input.yield(call) } else { input.finish() }
        }
        Task {
            // One after the other, in the order given
            for await call in calls {
                switch call.command {
                case .show(let request):
                    var problem: String?
                    do { try await sender.show(request) } catch { problem = error.localizedDescription }
                    write(.shown(number: call.number, error: problem))
                case .remove(let id):
                    sender.remove(id)
                case .delivered:
                    write(.delivered(number: call.number, ids: await sender.delivered()))
                }
            }
            // Removing is asynchronous; reading the list waits for it
            _ = await sender.delivered()
            exit(0)
        }
    }

    private static func write(_ event: SenderPipe.Event) {
        try? FileHandle.standardOutput.write(contentsOf: SenderPipe.line(event))
    }
}
