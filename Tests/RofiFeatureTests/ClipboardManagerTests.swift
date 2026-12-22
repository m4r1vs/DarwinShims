import AppKit
import Foundation
import Testing
@testable import RofiFeature

/// False where no user is logged in, such as in a Nix build.
private let hasPasteboard: Bool = {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("darwin-shims-probe-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    return pasteboard.setString("x", forType: .string) && pasteboard.string(forType: .string) == "x"
}()

@Suite(.enabled(if: hasPasteboard)) final class ClipboardManagerTests {
    private let root: URL
    private let fm = FileManager.default

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func recordsAndRestores() throws {
        let clipDir = root.appendingPathComponent("clipboard", isDirectory: true)
        let pb = NSPasteboard(name: NSPasteboard.Name("darwin-shims-test-\(UUID().uuidString)"))
        let cm = ClipboardManager(storageDir: clipDir, pasteboard: pb, maxEntries: 5)

        // 1.1 Capture text
        pb.clearContents()
        pb.setString("First copied line\nwith newline", forType: .string)
        cm.pollPasteboard()
        #expect(cm.entries.count == 1, "Captured first text entry")
        #expect(cm.entries[0].text == "First copied line\nwith newline", "Stored exact multiline text")

        // Check permissions (0700 dir, 0600 history.json)
        if let dirAttrs = try? fm.attributesOfItem(atPath: clipDir.path),
           let dirPosix = dirAttrs[.posixPermissions] as? NSNumber {
            #expect(dirPosix.intValue & 0o777 == 0o700, "Clipboard dir has 0700 permissions")
        }
        if let fileAttrs = try? fm.attributesOfItem(atPath: cm.historyFileURL.path),
           let filePosix = fileAttrs[.posixPermissions] as? NSNumber {
            #expect(filePosix.intValue & 0o777 == 0o600, "history.json has 0600 permissions")
        }

        // 1.2 Capture second text and verify newest-first order
        pb.clearContents()
        pb.setString("Second entry", forType: .string)
        cm.pollPasteboard()
        #expect(cm.entries.count == 2, "Captured second text entry")
        #expect(cm.entries[0].text == "Second entry", "Newest entry is at index 0")

        // 1.3 Deduplication promotes existing text entry to top
        pb.clearContents()
        pb.setString("First copied line\nwith newline", forType: .string)
        cm.pollPasteboard()
        #expect(cm.entries.count == 2, "Duplicate text did not increase entry count")
        #expect(cm.entries[0].text == "First copied line\nwith newline", "Re-copied entry promoted to top")

        // 1.4 Concealed / transient pasteboard types are excluded
        for excludedType in ClipboardManager.excludedPasteboardTypes {
            pb.clearContents()
            let item = NSPasteboardItem()
            item.setString("SUPER_SECRET_PASSWORD_\(excludedType)", forType: .string)
            item.setData(Data([1]), forType: NSPasteboard.PasteboardType(excludedType))
            pb.writeObjects([item])
            cm.pollPasteboard()
        }
        #expect(cm.entries.count == 2, "All concealed/transient entries were excluded")
        #expect(!cm.entries.contains(where: { ($0.text ?? "").contains("SUPER_SECRET") }), "No secret leaked into history")

        // 1.5 Image capture (1x1 PNG) + SHA-256 dedup
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let pngData = rep.representation(using: .png, properties: [:])!
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        cm.pollPasteboard()
        #expect(cm.entries.count == 3, "Captured PNG image entry")
        #expect(cm.entries[0].kind == .image, "Top entry is image")
        #expect(cm.entries[0].imageWidth == 16, "Image width is 16")
        #expect(cm.entries[0].imageHeight == 8, "Image height is 8")
        let savedImgPath = cm.imagesDir.appendingPathComponent(cm.entries[0].imageFileName!).path
        #expect(fm.fileExists(atPath: savedImgPath), "Image PNG saved on disk")

        // Re-copy same image -> deduplicated by SHA-256
        pb.clearContents()
        pb.setData(pngData, forType: .png)
        cm.pollPasteboard()
        #expect(cm.entries.count == 3, "Duplicate image deduplicated by SHA-256")

        // 1.6 toRofiItems formatting
        let rofiItems = cm.toRofiItems()
        #expect(rofiItems.count == 3, "toRofiItems returns 3 items")
        #expect(rofiItems[0].displayText == "Image 16×8", "Image item title formatted as Image W×H")
        #expect(rofiItems[0].iconPath == savedImgPath, "Image item iconPath points to saved PNG")
        #expect(rofiItems[1].displayText == "First copied line with newline", "Multiline text flattened to single-line preview")
        #expect(rofiItems[1].subtitle == "just now", "Relative age subtitle populated")

        // 1.7 Multi-select text restore & self-write suppression
        let id1 = cm.entries[1].id
        let id2 = cm.entries[2].id
        let restoredMulti = cm.restoreEntries(ids: [id1, id2])
        #expect(restoredMulti == "First copied line\nwith newline\nSecond entry", "Multi-select restore joins text with newline")
        #expect(pb.string(forType: .string) == "First copied line\nwith newline\nSecond entry", "NSPasteboard updated with joined text")
        cm.pollPasteboard()
        #expect(cm.entries.count == 3, "Self-write suppressed on pollPasteboard()")

        // 1.8 Image restore
        let imgId = cm.entries[0].id
        _ = cm.restoreEntries(ids: [imgId])
        #expect(pb.data(forType: .png) == pngData, "Image restored onto NSPasteboard as PNG")
        cm.pollPasteboard()
        #expect(cm.entries.count == 3, "Self-write of restored image suppressed")

        // 1.9 Max entries eviction prunes old image file
        for i in 0..<6 {
            cm.captureText("Evictor text #\(i)")
        }
        #expect(cm.entries.count == 5, "History capped at maxEntries (5)")
        #expect(!fm.fileExists(atPath: savedImgPath), "Evicted image PNG pruned from disk")

        // 1.10 Reload from disk preserves history
        let cm2 = ClipboardManager(storageDir: clipDir, pasteboard: pb, maxEntries: 5)
        #expect(cm2.entries.count == 5, "Reloaded 5 entries from persisted history.json")
        #expect(cm2.entries[0].text == "Evictor text #5", "Persisted newest entry matches")
    }
}
