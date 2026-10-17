import Foundation

public struct ScriptExecutionResult {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let promptDirective: String?
    public let noCustomDirective: Bool?
    public let markupRowsDirective: Bool?
    public let items: [RofiItem]

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        promptDirective: String? = nil,
        noCustomDirective: Bool? = nil,
        markupRowsDirective: Bool? = nil,
        items: [RofiItem] = []
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.promptDirective = promptDirective
        self.noCustomDirective = noCustomDirective
        self.markupRowsDirective = markupRowsDirective
        self.items = items
    }
}

public enum ScriptRunner {
    public static func run(
        scriptPath: String,
        argument: String? = nil,
        rofiInfo: String? = nil,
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
        if let info = rofiInfo {
            processEnv["ROFI_INFO"] = info
        }
        p.environment = processEnv

        if !cwd.isEmpty, FileManager.default.fileExists(atPath: cwd) {
            p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        p.standardOutput = stdoutPipe
        p.standardError = stderrPipe

        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return ScriptExecutionResult(
                exitCode: 1,
                stdout: "",
                stderr: error.localizedDescription
            )
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let stdoutStr = String(data: outData, encoding: .utf8) ?? ""
        let stderrStr = String(data: errData, encoding: .utf8) ?? ""

        var promptDir: String? = nil
        var noCustomDir: Bool? = nil
        var markupRowsDir: Bool? = nil
        var parsedItems: [RofiItem] = []

        let lines = stdoutStr.components(separatedBy: "\n")
        var originalIdx = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty && line.isEmpty { continue }

            if line.hasPrefix("\0prompt\u{1F}") {
                let parts = line.components(separatedBy: "\u{1F}")
                if parts.count >= 2 {
                    promptDir = parts[1]
                }
                continue
            }
            if line.hasPrefix("\0no-custom\u{1F}") {
                let parts = line.components(separatedBy: "\u{1F}")
                if parts.count >= 2 {
                    noCustomDir = (parts[1].lowercased() == "true")
                }
                continue
            }
            if line.hasPrefix("\0markup-rows\u{1F}") {
                let parts = line.components(separatedBy: "\u{1F}")
                if parts.count >= 2 {
                    markupRowsDir = (parts[1].lowercased() == "true")
                }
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
            items: parsedItems
        )
    }
}
