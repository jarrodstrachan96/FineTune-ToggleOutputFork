// FineTune/Utilities/LegacyAppMigration.swift
import Foundation
import ServiceManagement
import os

/// FinerTune was called FineTune (bundle ID com.finetuneapp.FineTune) until 1.9.0.2.
/// On the first launch under the new name, copies the old app's settings, presets,
/// AutoEQ profiles and shortcuts across. Copies rather than moves, so an older
/// FineTune left installed keeps working.
enum LegacyAppMigration {
    static let legacyBundleID = "com.finetuneapp.FineTune"
    static let legacyFolderName = "FineTune"
    static let folderName = "FinerTune"
    private static let doneKey = "migratedFromFineTune"
    private static let logger = Logger(subsystem: "com.finetuneapp.FinerTune", category: "LegacyAppMigration")

    /// True when this process is Xcode's test host: it shares the app's bundle ID,
    /// settings and login item, so the one-time steps below must not run in it.
    static var isTestHost: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("XCTest") }
    }

    /// Run before anything reads settings or UserDefaults.
    static func runIfNeeded(
        defaults: UserDefaults = .standard,
        supportDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    ) {
        guard !isTestHost, !defaults.bool(forKey: doneKey) else { return }
        copySupportFolder(in: supportDirectory)
        copyDefaults(into: defaults)
        defaults.set(true, forKey: doneKey)
    }

    /// Login items are registered per app, so FineTune's "Launch at login" doesn't
    /// carry over with its settings. Once, if the copied setting is on, register
    /// FinerTune too. (The old app stays registered until it's deleted.)
    static func registerLoginItemIfNeeded(wanted: Bool, defaults: UserDefaults = .standard) {
        let key = "loginItemCarriedOver"
        guard !isTestHost, !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        guard wanted, SMAppService.mainApp.status != .enabled else { return }
        do {
            try SMAppService.mainApp.register()
            logger.info("Registered FinerTune to launch at login, as FineTune was")
        } catch {
            logger.error("Couldn't register FinerTune to launch at login: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func copySupportFolder(in supportDirectory: URL) {
        let fm = FileManager.default
        let old = supportDirectory.appendingPathComponent(legacyFolderName, isDirectory: true)
        let new = supportDirectory.appendingPathComponent(folderName, isDirectory: true)
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        do {
            try fm.copyItem(at: old, to: new)
            logger.info("Copied FineTune's settings to \(new.path, privacy: .public)")
        } catch {
            logger.error("Couldn't copy FineTune's settings: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func copyDefaults(into defaults: UserDefaults, from legacy: [String: Any]? = nil) {
        guard let legacy = legacy ?? defaults.persistentDomain(forName: legacyBundleID) else { return }
        var copied = 0
        for (key, value) in legacy where defaults.object(forKey: key) == nil {
            // Sparkle's state belongs to the old updater.
            if key.hasPrefix("SU") { continue }
            defaults.set(value, forKey: key)
            copied += 1
        }
        if copied > 0 { logger.info("Copied \(copied) preferences from FineTune") }
    }
}
