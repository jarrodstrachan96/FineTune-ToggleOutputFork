// FineTune/Shortcuts/OutputDeviceToggler.swift
import AppKit
import CoreAudio
import os

/// Performs the "Toggle Output Device" hotkey.
@MainActor
protocol OutputDeviceToggling: AnyObject {
    func toggleOutputDevice()
}

/// Switches the Mac's default output to the next device in the user's
/// toggle list (the devices marked with the toggle icon in the popup).
///
/// Order follows the popup's device-priority order. If the current default
/// isn't in the list, the first listed device is chosen. Disconnected devices
/// are skipped; they stay in the list and rejoin the cycle when reconnected.
@MainActor
final class OutputDeviceToggler: OutputDeviceToggling {
    private static let logger = Logger(
        subsystem: "com.finetuneapp.FineTune",
        category: "OutputDeviceToggler"
    )

    private let audioEngine: AudioEngine
    private let hud: HUDWindowController

    init(audioEngine: AudioEngine, hud: HUDWindowController) {
        self.audioEngine = audioEngine
        self.hud = hud
    }

    func toggleOutputDevice() {
        let settings = audioEngine.settingsManager
        let candidates = audioEngine.prioritySortedOutputDevices
            .filter { settings.isInOutputToggle($0.uid) }

        guard let next = Self.nextDevice(
            in: candidates,
            currentID: audioEngine.deviceVolumeMonitor.defaultDeviceID
        ) else {
            hud.showOutputToggleNeedsDevicesHUD()
            return
        }

        guard audioEngine.setDefaultOutputDevice(next.id) else {
            Self.logger.error("Toggle Output Device: failed to set \(next.name, privacy: .public) as default output")
            return
        }

        let icon = DeviceIconResolver.displayIcon(
            overrideSymbol: settings.getDeviceIconOverride(for: next.uid),
            automatic: next.icon,
            deviceName: next.name
        )
        hud.showOutputDeviceHUD(deviceName: next.name, icon: icon)
    }

    /// The device after `currentID` in `candidates`, wrapping round; the first
    /// candidate when `currentID` isn't listed. Nil when fewer than two candidates.
    nonisolated static func nextDevice(in candidates: [AudioDevice], currentID: AudioDeviceID) -> AudioDevice? {
        guard candidates.count >= 2 else { return nil }
        guard let index = candidates.firstIndex(where: { $0.id == currentID }) else {
            return candidates[0]
        }
        return candidates[(index + 1) % candidates.count]
    }
}
