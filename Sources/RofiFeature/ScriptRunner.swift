import Foundation

nonisolated public struct ScriptExecutionResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let promptDirective: String?
    public let noCustomDirective: Bool?
    public let markupRowsDirective: Bool?
    public let dataDirective: String?
    public let messageDirective: String?
    public let themeDirectives: [String]
    public let keepSelectionDirective: Bool?
    public let items: [RofiItem]

    public var themeDirective: String? {
        themeDirectives.isEmpty ? nil : themeDirectives.joined(separator: "\n")
    }

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        promptDirective: String? = nil,
        noCustomDirective: Bool? = nil,
        markupRowsDirective: Bool? = nil,
        dataDirective: String? = nil,
        messageDirective: String? = nil,
        themeDirectives: [String] = [],
        keepSelectionDirective: Bool? = nil,
        items: [RofiItem] = []
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.promptDirective = promptDirective
        self.noCustomDirective = noCustomDirective
        self.markupRowsDirective = markupRowsDirective
        self.dataDirective = dataDirective
        self.messageDirective = messageDirective
        self.themeDirectives = themeDirectives
        self.keepSelectionDirective = keepSelectionDirective
        self.items = items
    }
}

nonisolated public enum ScriptRunner {
    public static func runAsync(
        scriptPath: String,
        argument: String? = nil,
        rofiRetv: Int = 0,
        rofiInfo: String? = nil,
        rofiData: String? = nil,
        clientEnv: [String: String] = [:],
        cwd: String = ""
    ) async -> ScriptExecutionResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = run(
                    scriptPath: scriptPath,
                    argument: argument,
                    rofiRetv: rofiRetv,
                    rofiInfo: rofiInfo,
                    rofiData: rofiData,
                    clientEnv: clientEnv,
                    cwd: cwd
                )
                continuation.resume(returning: result)
            }
        }
    }

    public static func run(
        scriptPath: String,
        argument: String? = nil,
        rofiRetv: Int = 0,
        rofiInfo: String? = nil,
        rofiData: String? = nil,
        clientEnv: [String: String] = [:],
        cwd: String = ""
    ) -> ScriptExecutionResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: scriptPath)
        if let arg = argument {
            p.arguments = [arg]
        } else {
            p.arguments = []
        }

        var processEnv = ProcessInfo.processInfo.environment
        for (k, v) in clientEnv {
            processEnv[k] = v
        }
        processEnv["ROFI_RETV"] = "\(rofiRetv)"
        if let info = rofiInfo {
            processEnv["ROFI_INFO"] = info
        } else {
            processEnv.removeValue(forKey: "ROFI_INFO")
        }
        if let data = rofiData {
            processEnv["ROFI_DATA"] = data
        } else {
            processEnv.removeValue(forKey: "ROFI_DATA")
        }
        p.environment = processEnv

        if !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) {
            p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        p.standardOutput = stdoutPipe
        p.standardError = stderrPipe
        p.standardInput = FileHandle.nullDevice

        do {
            try p.run()
        } catch {
            return ScriptExecutionResult(
                exitCode: 1,
                stdout: "",
                stderr: error.localizedDescription
            )
        }

        // Drain stdout and stderr concurrently BEFORE waitUntilExit to prevent 64KB pipe deadlock
        let group = DispatchGroup()
        var outData = Data()
        var errData = Data()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.wait()
        p.waitUntilExit()

        let stdoutStr = String(data: outData, encoding: .utf8) ?? String(decoding: outData, as: UTF8.self)
        let stderrStr = String(data: errData, encoding: .utf8) ?? String(decoding: errData, as: UTF8.self)

        var promptDir: String? = nil
        var noCustomDir: Bool? = nil
        var markupRowsDir: Bool? = nil
        var dataDir: String? = nil
        var messageDir: String? = nil
        var themeDirs: [String] = []
        var keepSelectionDir: Bool? = nil
        var parsedItems: [RofiItem] = []

        let lines = stdoutStr.components(separatedBy: "\n")
        var originalIdx = 0
        for raw in lines {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line.isEmpty { continue }

            if line.hasPrefix("\0") {
                if let val = extractDirectiveValue(from: line, name: "prompt") {
                    promptDir = val
                } else if let val = extractDirectiveValue(from: line, name: "no-custom") {
                    noCustomDir = (val.trimmingCharacters(in: .whitespaces).lowercased() == "true")
                } else if let val = extractDirectiveValue(from: line, name: "markup-rows") {
                    markupRowsDir = (val.trimmingCharacters(in: .whitespaces).lowercased() == "true")
                } else if let val = extractDirectiveValue(from: line, name: "data") {
                    dataDir = val
                } else if let val = extractDirectiveValue(from: line, name: "message") {
                    messageDir = val
                } else if let val = extractDirectiveValue(from: line, name: "theme") {
                    themeDirs.append(val)
                } else if let val = extractDirectiveValue(from: line, name: "keep-selection") {
                    keepSelectionDir = (val.trimmingCharacters(in: .whitespaces).lowercased() == "true")
                }
                // All lines starting with \0 are global directives in rofi script protocol
                continue
            }

            let item = RofiItem(
                id: originalIdx,
                originalIndex: originalIdx,
                rawLine: line
            )
            parsedItems.append(item)
            originalIdx += 1
        }

        return ScriptExecutionResult(
            exitCode: p.terminationStatus,
            stdout: stdoutStr,
            stderr: stderrStr,
            promptDirective: promptDir,
            noCustomDirective: noCustomDir,
            markupRowsDirective: markupRowsDir,
            dataDirective: dataDir,
            messageDirective: messageDir,
            themeDirectives: themeDirs,
            keepSelectionDirective: keepSelectionDir,
            items: parsedItems
        )
    }

    public static func extractDirectiveValue(from line: String, name: String) -> String? {
        let prefix = "\0\(name)\u{1F}"
        guard line.hasPrefix(prefix) else { return nil }
        return String(line.dropFirst(prefix.count))
    }
}
