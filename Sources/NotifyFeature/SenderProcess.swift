import Foundation

/// What the app and a sender write to each other: one JSON object per line.
nonisolated enum SenderPipe {
    nonisolated enum Command: Codable, Equatable {
        case show(NotifyRequest)
        case remove(String)
        case delivered
    }

    nonisolated struct Call: Codable, Equatable {
        var number: Int
        var command: Command
    }

    nonisolated enum Event: Codable, Equatable {
        case shown(number: Int, error: String?)
        case delivered(number: Int, ids: [String])
        case answered(id: String, action: String)
    }

    /// The argument that tells a sender it was started by the app. Without it
    /// macOS opened the sender, on a click on an old notification.
    static let argument = "--serve"

    static func line(_ value: some Encodable) -> Data {
        // Strings, numbers and enums always encode
        ((try? JSONEncoder().encode(value)) ?? Data()) + Data("\n".utf8)
    }

    /// Calls back for every line, on the main thread and in order, then with nil.
    static func read<T: Decodable & Sendable>(_ file: FileHandle, as type: T.Type, _ handle: @escaping @MainActor (T?) -> Void) {
        // Only the handler uses it, one call at a time
        nonisolated(unsafe) var buffer = Data()
        file.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty { file.readabilityHandler = nil }
            buffer.append(data)
            var values: [T] = []
            while let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                if let value = try? JSONDecoder().decode(T.self, from: Data(buffer[..<end])) { values.append(value) }
                buffer = Data(buffer[(end + 1)...])
            }
            let isEnd = data.isEmpty
            DispatchQueue.main.async { [values] in
                MainActor.assumeIsolated {
                    values.forEach { handle($0) }
                    if isEnd { handle(nil) }
                }
            }
        }
    }
}

/// The sender app for one icon, in `Contents/Helpers/<icon>.app`. It runs while
/// a notification of it has an answer or an end to come, and a little longer.
final class SenderProcess: NotificationSender {
    var onAnswer: ((String, String) -> Void)?
    var onFailure: (() -> Void)?

    /// One run of the program.
    private final class Run {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        /// Starts the program and writes to it, so neither blocks the main thread.
        let queue = DispatchQueue(label: "dev.niveri.DarwinShims.sender")
        var calls: [Int: (SenderPipe.Event?) -> Void] = [:]
    }

    private let executable: URL
    private var run: Run?
    private var lastNumber = 0
    private var rested: Task<Void, Never>?
    private static let restingTime = Duration.seconds(10)
    /// It takes 0.1 s; the CLI gives up after 5 s.
    private static let timeout = Duration.seconds(2)

    init(executable: URL) {
        self.executable = executable
    }

    /// nil if there is no sender for this icon.
    convenience init?(icon: String) {
        guard let executable = Self.executable(for: icon, in: Bundle.main.bundleURL) else { return nil }
        self.init(executable: executable)
    }

    static func executable(for icon: String, in app: URL) -> URL? {
        guard !icon.isEmpty, !icon.hasPrefix("."), !icon.contains("/") else { return nil }
        let url = app.appendingPathComponent("Contents/Helpers/\(icon).app/Contents/MacOS/NotifySender")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    func start() {}

    /// Everything written so far is still carried out.
    func stop() {
        guard let run else { return }
        self.run = nil
        rested?.cancel()
        run.queue.sync { try? run.input.fileHandleForWriting.close() }
        run.calls.values.forEach { $0(nil) }
    }

    func rest() {
        guard run != nil, rested == nil else { return }
        rested = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.restingTime)) != nil else { return }
            self?.stop()
        }
    }

    func show(_ request: NotifyRequest) async throws {
        guard case .shown(_, let error) = await call(.show(request)) else {
            throw SenderError(errorDescription: "The sender did not answer")
        }
        if let error { throw SenderError(errorDescription: error) }
    }

    func remove(_ id: String) {
        write(.remove(id), number: 0, to: current())
    }

    func delivered() async -> [String] {
        guard case .delivered(_, let ids) = await call(.delivered) else { return [] }
        return ids
    }

    func permission() async -> String { "" }

    private func call(_ command: SenderPipe.Command) async -> SenderPipe.Event? {
        let run = current()
        lastNumber += 1
        let number = lastNumber
        return await withCheckedContinuation { continuation in
            let timeout = Task { [weak self] in
                guard (try? await Task.sleep(for: Self.timeout)) != nil else { return }
                self?.ended(run)
            }
            run.calls[number] = { event in
                timeout.cancel()
                run.calls[number] = nil
                continuation.resume(returning: event)
            }
            write(command, number: number, to: run)
        }
    }

    private func write(_ command: SenderPipe.Command, number: Int, to run: Run) {
        let line = SenderPipe.line(SenderPipe.Call(number: number, command: command))
        let file = run.input.fileHandleForWriting
        run.queue.async { try? file.write(contentsOf: line) }
    }

    /// The running program, or a new one.
    private func current() -> Run {
        rested?.cancel()
        rested = nil
        if let run { return run }
        let run = Run()
        self.run = run
        SenderPipe.read(run.output.fileHandleForReading, as: SenderPipe.Event.self) { [weak self] event in
            switch event {
            case .shown(let number, _), .delivered(let number, _): run.calls[number]?(event)
            case .answered(let id, let action): self?.onAnswer?(id, action)
            case nil: self?.ended(run)
            }
        }
        let process = run.process
        process.executableURL = executable
        process.arguments = [SenderPipe.argument]
        process.standardInput = run.input
        process.standardOutput = run.output
        process.standardError = FileHandle.nullDevice
        run.queue.async { [weak self] in
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(run) } }
            }
        }
        return run
    }

    /// It quit by itself, did not start or does not answer. One that hangs is
    /// stopped, or it could still show what the app has shown instead.
    private func ended(_ run: Run) {
        let isCurrent = self.run === run
        if isCurrent { self.run = nil }
        run.queue.async {
            if run.process.isRunning { run.process.terminate() }
            try? run.input.fileHandleForWriting.close()
        }
        run.calls.values.forEach { $0(nil) }
        if isCurrent { onFailure?() }
    }
}
