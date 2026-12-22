import Foundation
import Testing
@testable import ShimsCore

@Suite struct StateMigrationTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("shims-\(UUID().uuidString)")
    private var old: URL { root.appendingPathComponent("RofiDarwin") }
    private var new: URL { root.appendingPathComponent("DarwinShims") }

    private func write(_ text: String, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try text.write(to: directory.appendingPathComponent("pins.json"), atomically: true, encoding: .utf8)
    }

    private func read(_ directory: URL) -> String? {
        try? String(contentsOf: directory.appendingPathComponent("pins.json"), encoding: .utf8)
    }

    @Test func copiesOnceAndKeepsTheSource() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("old", to: old)
        #expect(StateMigration.copyIfNeeded(from: old, to: new))
        #expect(read(new) == "old")
        #expect(read(old) == "old")

        try write("changed", to: old)
        #expect(!StateMigration.copyIfNeeded(from: old, to: new))
        #expect(read(new) == "old")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["DarwinShims", "RofiDarwin"])
    }

    @Test func doesNothingWithoutASource() {
        #expect(!StateMigration.copyIfNeeded(from: old, to: new))
        #expect(!FileManager.default.fileExists(atPath: new.path))
    }
}
