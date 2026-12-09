// FineTune/Views/Settings/Tabs/AudioTab.swift
import SwiftUI

@MainActor
struct AudioTab: View {
    @Bindable var settings: SettingsManager
    @Bindable var audioEngine: AudioEngine
    @Bindable var deviceVolumeMonitor: DeviceVolumeMonitor
    /// Input EQ (FinerTune Mic); nil hides its section.
    var inputEQRouter: InputEQRouter? = nil

    /// Memoized sorted output devices for the system-sounds picker.
    @State private var sortedOutputDevices: [AudioDevice] = []

    private var unifiedLoudnessToggleBinding: Binding<Bool> {
        Binding(
            get: {
                settings.appSettings.loudnessCompensationEnabled
                    && settings.appSettings.loudnessEqualizationEnabled
            },
            set: { isEnabled in
                settings.appSettings.setUnifiedLoudnessEnabled(isEnabled)
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                volumeSection
                devicesSection
                if let inputEQRouter {
                    fineTuneMicSection(inputEQRouter)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear { updateSortedDevices() }
        .onChange(of: audioEngine.outputDevices) { _, _ in updateSortedDevices() }
        .onChange(of: settings.appSettings.lockInputDevice) { oldValue, newValue in
            if !oldValue && newValue {
                audioEngine.handleInputLockEnabled()
            }
        }
        .onChange(of: settings.appSettings.loudnessCompensationEnabled) { _, newValue in
            audioEngine.setLoudnessCompensationEnabled(newValue)
        }
        .onChange(of: settings.appSettings.loudnessEqualizationEnabled) { _, newValue in
            audioEngine.setLoudnessEqualizationEnabled(newValue)
        }
    }

    // MARK: - Volume

    private var volumeSection: some View {
        SettingsSection("Volume") {
            SettingsRow(
                "Default Volume",
                description: "Initial volume for new apps"
            ) {
                VolumeSlider(
                    $settings.appSettings.defaultNewAppVolume,
                    range: 0.1...1.0,
                    width: 280
                )
            }
            SettingsRowDivider()
            SettingsRow(
                "Loudness Compensation",
                description: "Boost low frequencies at low volume"
            ) {
                Toggle("", isOn: unifiedLoudnessToggleBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
        }
    }

    // MARK: - Devices

    private var devicesSection: some View {
        SettingsSection("Devices") {
            SettingsRow(
                "Lock Input Device",
                description: "Prevent auto-switching when devices connect"
            ) {
                Toggle("", isOn: $settings.appSettings.lockInputDevice)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            SettingsRowDivider()
            SettingsRow(
                "System Sounds",
                description: "Where alerts and effects play"
            ) {
                SystemSoundsDevicePicker(
                    devices: sortedOutputDevices,
                    deviceIconOverrides: audioEngine.settingsManager.deviceIconOverrides,
                    selectedDeviceUID: deviceVolumeMonitor.systemDeviceUID,
                    defaultDeviceUID: deviceVolumeMonitor.defaultDeviceUID,
                    isFollowingDefault: deviceVolumeMonitor.isSystemFollowingDefault,
                    onDeviceSelected: { deviceUID in
                        if let device = sortedOutputDevices.first(where: { $0.uid == deviceUID }) {
                            deviceVolumeMonitor.setSystemDeviceExplicit(device.id)
                        }
                    },
                    onSelectFollowDefault: {
                        deviceVolumeMonitor.setSystemFollowDefault()
                    }
                )
            }
            SettingsRowDivider()
            SettingsRow(
                "Alert Volume",
                description: "Volume for alerts and notifications"
            ) {
                VolumeSlider(
                    Binding(
                        get: { deviceVolumeMonitor.alertVolume },
                        set: { deviceVolumeMonitor.setAlertVolume($0) }
                    ),
                    range: 0...1,
                    width: 280
                )
            }
            .task {
                // No CoreAudio listener for alert volume — must poll via AppleScript.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    deviceVolumeMonitor.refreshAlertVolume()
                }
            }
        }
    }

    private func updateSortedDevices() {
        sortedOutputDevices = audioEngine.prioritySortedOutputDevices
    }

    // MARK: - FinerTune Mic

    private func fineTuneMicSection(_ router: InputEQRouter) -> some View {
        SettingsSection("Input EQ") {
            SettingsRow(
                "FinerTune Mic",
                description: fineTuneMicDescription(router.installState, isCapturing: router.isCapturing)
            ) {
                HStack(spacing: 8) {
                    if router.isInstalling {
                        ProgressView().controlSize(.small)
                    }
                    switch router.installState {
                    case .installed:
                        Button("Uninstall…") { Task { await router.uninstallDriver() } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(router.isInstalling)
                    case .updateAvailable, .notInstalled, .needsAudioRestart:
                        Button(router.installState == .updateAvailable ? "Update" : "Install") {
                            Task { await router.installDriver() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(router.isInstalling)
                    case .unavailable:
                        EmptyView()
                    }
                }
            }
            if let error = router.lastError {
                SettingsRowDivider()
                SettingsRow("Problem", description: error) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }

    private func fineTuneMicDescription(_ state: FinerTuneMicDriver.InstallState, isCapturing: Bool) -> String {
        switch state {
        case .installed, .updateAvailable:
            let base = "Virtual microphone that carries each mic's EQ to other apps. Turn the EQ on from the slider icon next to a microphone in the menu's Input tab."
            return isCapturing ? base + " In use now." : base
        case .notInstalled:
            return "Not installed. Installing adds a virtual microphone so the Input tab's EQ reaches other apps (needs your password; sound stops for a moment)."
        case .needsAudioRestart:
            return "Installed, but macOS audio hasn't loaded it yet. Install again to restart macOS audio."
        case .unavailable:
            return "This copy of FinerTune was built without the FinerTune Mic driver."
        }
    }
}
