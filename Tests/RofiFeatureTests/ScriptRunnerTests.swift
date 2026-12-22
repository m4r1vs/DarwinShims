import AppKit
import Foundation
import Testing
@testable import RofiFeature

@Suite final class ScriptRunnerTests {
    private let root: URL
    private let fm = FileManager.default

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// More output than a pipe holds, on both streams, must not block the script.
    @Test func readsBigOutputAndDirectives() throws {
        let bigScript = root.appendingPathComponent("big_output.sh")
        let bigScriptContent = """
        #!/bin/sh
        printf '\\0prompt\\037Big Script\\n'
        printf '\\0data\\037state:42\\n'
        printf '\\0message\\037Status OK\\n'
        printf '\\0theme\\037entry { placeholder: "Filter big..."; }\\n'
        printf '\\0keep-selection\\037true\\n'
        printf 'Header Row\\0nonselectable\\037true\\n'
        i=0
        while [ "$i" -lt 2500 ]; do
          printf 'Row %04d — %s\\0info\\037id:%d\\n' "$i" "0123456789abcdef0123456789abcdef0123456789abcdef" "$i"
          if [ $((i % 20)) -eq 0 ]; then
            printf 'stderr log chunk %04d 0123456789abcdef0123456789abcdef\\n' "$i" >&2
          fi
          i=$((i + 1))
        done
        """
        try bigScriptContent.write(to: bigScript, atomically: true, encoding: .utf8)
        chmod(bigScript.path, 0o755)

        let bigRes = ScriptRunner.run(scriptPath: bigScript.path, rofiRetv: 0)
        #expect(bigRes.exitCode == 0, "Big >100KB script exited 0 without pipe deadlock")
        #expect(bigRes.stdout.utf8.count > 100_000, "Captured >100KB stdout (\(bigRes.stdout.utf8.count) bytes)")
        #expect(bigRes.promptDirective == "Big Script", "Parsed \\0prompt directive")
        #expect(bigRes.dataDirective == "state:42", "Parsed \\0data directive")
        #expect(bigRes.messageDirective == "Status OK", "Parsed \\0message directive")
        #expect(bigRes.keepSelectionDirective == true, "Parsed \\0keep-selection directive")
        #expect(bigRes.themeDirectives.count == 1, "Parsed \\0theme directive")
        #expect(bigRes.items.count == 2501, "Parsed all 2501 items without losing lines")
        #expect(bigRes.items[0].isNonSelectable, "Parsed per-item \\0nonselectable\\x1ftrue")
        #expect(bigRes.items[1].info == "id:0", "Parsed per-item \\0info")
    }
}
