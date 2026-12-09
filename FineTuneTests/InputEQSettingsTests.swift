// FineTuneTests/InputEQSettingsTests.swift
import Testing
import Foundation
@testable import FineTune

@Suite("Input EQ settings")
@MainActor
struct InputEQSettingsTests {
    private func makeManager() -> (SettingsManager, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InputEQSettingsTests-\(UUID().uuidString)")
        return (SettingsManager(directory: directory), directory)
    }

    @Test("A microphone's EQ is off and flat until set")
    func defaultsOff() {
        let (manager, directory) = makeManager()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = manager.getInputEQSettings(for: "mic-1")
        #expect(settings.isEnabled == false)
        #expect(settings.bandGains == Array(repeating: 0, count: EQSettings.bandCount))
    }

    @Test("EQ and source microphone persist across reloads")
    func persists() {
        let (manager, directory) = makeManager()
        defer { try? FileManager.default.removeItem(at: directory) }
        let eq = EQSettings(bandGains: [3, 2, 1, 0, 0, 0, 0, 1, 2, 3], isEnabled: true)
        manager.setInputEQSettings(eq, for: "mic-1")
        manager.setInputEQSourceUID("mic-1")
        manager.flushSync()

        let reloaded = SettingsManager(directory: directory)
        #expect(reloaded.getInputEQSettings(for: "mic-1") == eq)
        #expect(reloaded.getInputEQSettings(for: "mic-2").isEnabled == false)
        #expect(reloaded.inputEQSourceUID == "mic-1")
    }

    @Test("FinerTune Mic's own devices are recognised")
    func driverDevices() {
        #expect(FinerTuneMicDriver.isDriverDevice(uid: FinerTuneMicDriver.micUID))
        #expect(FinerTuneMicDriver.isDriverDevice(uid: FinerTuneMicDriver.feedUID))
        #expect(!FinerTuneMicDriver.isDriverDevice(uid: "BuiltInMicrophoneDevice"))
    }
}
