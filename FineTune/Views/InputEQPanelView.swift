// FineTune/Views/InputEQPanelView.swift
import AVFoundation
import SwiftUI

/// The equalizer for one microphone, shown under its row in the Input tab.
///
/// The EQ reaches other apps through FinerTune Mic, so until that driver is
/// installed this shows an install card instead.
struct InputEQPanelView: View {
    let device: AudioDevice
    /// This microphone is FineTune's selected input.
    let isSelected: Bool
    @Bindable var router: InputEQRouter
    let settingsManager: SettingsManager

    @State private var settings: EQSettings

    init(device: AudioDevice, isSelected: Bool, router: InputEQRouter, settingsManager: SettingsManager) {
        self.device = device
        self.isSelected = isSelected
        self.router = router
        self.settingsManager = settingsManager
        _settings = State(initialValue: router.eqSettings(for: device.uid))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if router.isDriverReady {
                EQPanelView(
                    settings: $settings,
                    userPresets: settingsManager.getUserPresets(),
                    onPresetSelected: { preset in apply(gains: preset.settings) },
                    onUserPresetSelected: { preset in apply(gains: preset.settings) },
                    onSettingsChanged: { router.setEQSettings($0, for: device.uid) },
                    onSavePreset: { name, eq in settingsManager.createUserPreset(name: name, settings: eq) },
                    onDeleteUserPreset: { settingsManager.deleteUserPreset(id: $0) },
                    onRenameUserPreset: { id, name in settingsManager.updateUserPreset(id: id, name: name) }
                )
                status
            } else {
                installCard
            }
            if let error = router.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.bottom, DesignTokens.Spacing.xs)
    }

    /// Applies a preset's curve without changing the on/off switch (turning the input
    /// EQ on changes the Mac's default input, so only the switch should do that).
    private func apply(gains preset: EQSettings) {
        var updated = preset
        updated.isEnabled = settings.isEnabled
        settings = updated
        router.setEQSettings(updated, for: device.uid)
    }

    // MARK: - Status

    @ViewBuilder
    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: statusSymbol)
                .foregroundStyle(statusColor)
            Text(statusText)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if needsMicrophoneAccess {
                Button("Open Settings") { router.openMicrophonePrivacySettings() }
                    .buttonStyle(.link)
            } else if router.installState == .updateAvailable {
                Button("Update FinerTune Mic") { Task { await router.installDriver() } }
                    .buttonStyle(.link)
                    .disabled(router.isInstalling)
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 4)
    }

    private var needsMicrophoneAccess: Bool {
        settings.isEnabled && (router.microphoneAccess == .denied || router.microphoneAccess == .restricted)
    }

    private var statusText: String {
        if !settings.isEnabled {
            return "Turn on EQ to send this microphone to apps through FinerTune Mic."
        }
        if needsMicrophoneAccess {
            return "FinerTune needs Microphone access to equalize this microphone."
        }
        if !isSelected {
            return "Takes effect when this microphone is selected."
        }
        if router.isCapturing {
            return "Live: apps recording from FinerTune Mic hear this EQ."
        }
        return "Ready: FinerTune Mic is the Mac's input. The mic opens when an app starts recording."
    }

    private var statusSymbol: String {
        if !settings.isEnabled { return "info.circle" }
        if needsMicrophoneAccess { return "exclamationmark.triangle.fill" }
        if isSelected && router.isCapturing { return "waveform" }
        return "checkmark.circle"
    }

    private var statusColor: Color {
        if needsMicrophoneAccess { return .orange }
        if settings.isEnabled && isSelected && router.isCapturing { return DesignTokens.Colors.accentPrimary }
        return DesignTokens.Colors.textTertiary
    }

    // MARK: - Install

    private var installCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Input EQ needs FinerTune Mic", systemImage: "mic.badge.plus")
                .font(.system(size: 12, weight: .semibold))
            Text(installDescription)
                .font(.system(size: 11))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if router.installState != .unavailable {
                HStack(spacing: 8) {
                    Button(router.installState == .needsAudioRestart ? "Finish Installing" : "Install FinerTune Mic") {
                        Task { await router.installDriver() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(router.isInstalling)
                    if router.isInstalling {
                        ProgressView().controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(DesignTokens.Colors.recessedBackground)
        }
        .padding(.top, DesignTokens.Spacing.xs)
    }

    private var installDescription: String {
        switch router.installState {
        case .unavailable:
            return "This copy of FinerTune was built without the FinerTune Mic driver. Build it with scripts/build-local-install.sh."
        case .needsAudioRestart:
            return "FinerTune Mic is installed but macOS audio hasn't loaded it yet. Finishing restarts macOS audio (sound stops for a moment) and reopens FinerTune."
        default:
            return "Apps can't be given an equalized microphone directly, so FinerTune adds a virtual microphone, FinerTune Mic, that carries this EQ. macOS asks for your password, sound stops for a moment, and FinerTune reopens."
        }
    }
}
