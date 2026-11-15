// FineTuneTests/OutputDeviceTogglerTests.swift
import Testing
import Foundation
import CoreAudio
@testable import FineTune

@Suite("OutputDeviceToggler")
@MainActor
struct OutputDeviceTogglerTests {
    private func device(_ id: AudioDeviceID, _ uid: String) -> AudioDevice {
        AudioDevice(id: id, uid: uid, name: uid, icon: nil, supportsAutoEQ: false)
    }

    @Test("Fewer than two chosen devices gives no next device")
    func needsTwoDevices() {
        #expect(OutputDeviceToggler.nextDevice(in: [], currentID: 1) == nil)
        #expect(OutputDeviceToggler.nextDevice(in: [device(1, "a")], currentID: 1) == nil)
    }

    @Test("Moves to the next chosen device and wraps round")
    func cyclesAndWraps() {
        let list = [device(1, "a"), device(2, "b"), device(3, "c")]
        #expect(OutputDeviceToggler.nextDevice(in: list, currentID: 1)?.uid == "b")
        #expect(OutputDeviceToggler.nextDevice(in: list, currentID: 2)?.uid == "c")
        #expect(OutputDeviceToggler.nextDevice(in: list, currentID: 3)?.uid == "a")
    }

    @Test("Current device not chosen: goes to the first chosen device")
    func currentNotInList() {
        let list = [device(1, "a"), device(2, "b")]
        #expect(OutputDeviceToggler.nextDevice(in: list, currentID: 9)?.uid == "a")
    }

    @Test("Toggle membership persists across reload")
    func membershipPersists() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FineTuneTests-\(UUID().uuidString)")
        let settings = SettingsManager(directory: dir)
        settings.toggleOutputToggleMembership(uid: "speakers")
        settings.toggleOutputToggleMembership(uid: "headphones")
        settings.toggleOutputToggleMembership(uid: "headphones")
        #expect(settings.isInOutputToggle("speakers"))
        #expect(!settings.isInOutputToggle("headphones"))
        settings.flushSync()

        let reloaded = SettingsManager(directory: dir)
        #expect(reloaded.outputToggleDeviceUIDs == ["speakers"])
    }

    @Test("dispatch(.toggleOutputDevice) calls the toggler once")
    func registryDispatches() {
        final class RecordingToggler: OutputDeviceToggling {
            var count = 0
            func toggleOutputDevice() { count += 1 }
        }
        let toggler = RecordingToggler()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FineTuneTests-\(UUID().uuidString)")
        let registry = ShortcutsRegistry(
            settings: SettingsManager(directory: dir),
            popupController: RecordingPopupController(),
            resolver: StubTargetResolver(target: nil),
            audioEngine: RecordingAudioEngine(apps: []),
            hud: RecordingHUDController(),
            outputToggler: toggler
        )
        registry.dispatch(.toggleOutputDevice)
        #expect(toggler.count == 1)
        #expect(!ShortcutAction.toggleOutputDevice.supportsRepeat)
    }
}
