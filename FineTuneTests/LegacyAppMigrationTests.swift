import Foundation
import Testing
@testable import FineTune

@Suite("Legacy FineTune migration")
struct LegacyAppMigrationTests {
    @Test("copies the old support folder once and never overwrites the new one")
    func copiesSupportFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("FineTune")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appendingPathComponent("settings.json"))

        LegacyAppMigration.copySupportFolder(in: root)
        let new = root.appendingPathComponent("FinerTune/settings.json")
        #expect(try String(contentsOf: new, encoding: .utf8) == "old")
        #expect(FileManager.default.fileExists(atPath: old.appendingPathComponent("settings.json").path))

        try Data("new".utf8).write(to: new)
        LegacyAppMigration.copySupportFolder(in: root)
        #expect(try String(contentsOf: new, encoding: .utf8) == "new")
    }

    @Test("copies old preferences without overwriting or bringing Sparkle's")
    func copiesDefaults() throws {
        let suite = "LegacyAppMigrationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("mine", forKey: "kept")

        LegacyAppMigration.copyDefaults(into: defaults, from: [
            "KeyboardShortcuts_toggle-output-device": "{\"carbonKeyCode\":14}",
            "kept": "theirs",
            "SUEnableAutomaticChecks": true,
        ])
        #expect(defaults.string(forKey: "KeyboardShortcuts_toggle-output-device") == "{\"carbonKeyCode\":14}")
        #expect(defaults.string(forKey: "kept") == "mine")
        #expect(defaults.object(forKey: "SUEnableAutomaticChecks") == nil)
    }
}
