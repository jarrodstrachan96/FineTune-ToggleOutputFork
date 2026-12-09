// FineTune/Views/Rows/InputDeviceRow.swift
import SwiftUI

/// A row displaying an input device (microphone) with volume controls
/// Used in the Input Devices section
struct InputDeviceRow: View {
    let device: AudioDevice
    let isDefault: Bool
    let volume: Float
    let isMuted: Bool
    let onSetDefault: () -> Void
    let onVolumeChange: (Float) -> Void
    let onMuteToggle: () -> Void
    let isFocused: Bool
    let iconOverrideSymbol: String?
    /// The input EQ panel under this row is open.
    let isEQExpanded: Bool
    /// The EQ is switched on for this microphone.
    let isEQOn: Bool
    /// Opens/closes the input EQ panel. Nil hides the EQ button.
    let onEQToggle: (() -> Void)?

    @State private var isEQButtonHovered = false

    @State private var sliderValue: Double
    @State private var isEditing = false
    /// Suppresses write-back when slider is being synced from a device volume change.
    /// Breaks the quantization feedback loop on USB DACs with discrete dB steps.
    @State private var isUpdatingSliderFromDevice = false

    /// The displayed percentage value, matching EditablePercentage's formula.
    private var displayedPercentage: Int { Int(round(sliderValue * 100)) }

    /// Show muted icon when system muted OR displayed volume is 0%.
    /// Uses percentage threshold (not exact sliderValue == 0) because SwiftUI Slider
    /// and volume clamping can leave sliderValue at tiny non-zero values (e.g. 0.003)
    /// that display as "0%" but fail exact Double equality.
    private var showMutedIcon: Bool { isMuted || displayedPercentage == 0 }

    /// Default volume to restore when unmuting from 0 (50%)
    private let defaultUnmuteVolume: Double = 0.5

    private var displayIcon: NSImage? {
        DeviceIconResolver.displayIcon(
            overrideSymbol: iconOverrideSymbol,
            automatic: device.icon,
            deviceName: device.name
        )
    }

    init(
        device: AudioDevice,
        isDefault: Bool,
        volume: Float,
        isMuted: Bool,
        onSetDefault: @escaping () -> Void,
        onVolumeChange: @escaping (Float) -> Void,
        onMuteToggle: @escaping () -> Void,
        isFocused: Bool = false,
        iconOverrideSymbol: String? = nil,
        isEQExpanded: Bool = false,
        isEQOn: Bool = false,
        onEQToggle: (() -> Void)? = nil
    ) {
        self.device = device
        self.isDefault = isDefault
        self.volume = volume
        self.isMuted = isMuted
        self.onSetDefault = onSetDefault
        self.onVolumeChange = onVolumeChange
        self.onMuteToggle = onMuteToggle
        self.isFocused = isFocused
        self.iconOverrideSymbol = iconOverrideSymbol
        self.isEQExpanded = isEQExpanded
        self.isEQOn = isEQOn
        self.onEQToggle = onEQToggle
        self._sliderValue = State(initialValue: Double(volume))
    }

    var body: some View {
        deviceHeader
            .contentShape(Rectangle())
            .onTapGesture {
                if !isDefault {
                    onSetDefault()
                }
            }
            .hoverableRow(isFocused: isFocused)
            .onChange(of: volume) { _, newValue in
                // Skip external sync mid-drag.
                guard !isEditing else { return }
                let newSlider = Double(newValue)
                guard newSlider != sliderValue else { return }
                isUpdatingSliderFromDevice = true
                sliderValue = newSlider
            }
    }

    // MARK: - Device Header

    private var deviceHeader: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            DeviceBadge(icon: displayIcon, isSelected: isDefault, fallbackSymbol: "mic")

            // Device name
            Text(device.name)
                .font(DesignTokens.Typography.rowName)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Mute button (mic icon)
            InputMuteButton(isMuted: showMutedIcon) {
                if showMutedIcon {
                    // Unmute: restore to default if displayed as 0%
                    if displayedPercentage == 0 {
                        sliderValue = defaultUnmuteVolume
                    }
                    if isMuted {
                        onMuteToggle()
                    }
                } else {
                    // Mute
                    onMuteToggle()
                }
            }

            // Volume slider (Liquid Glass)
            LiquidGlassSlider(
                value: $sliderValue,
                onEditingChanged: { editing in
                    isEditing = editing
                }
            )
            .opacity(showMutedIcon ? 0.5 : 1.0)
            .onChange(of: sliderValue) { _, newValue in
                // Skip write-back when syncing from device (breaks USB DAC quantization spiral)
                if isUpdatingSliderFromDevice {
                    isUpdatingSliderFromDevice = false
                    return
                }
                onVolumeChange(Float(newValue))
                // Auto-unmute when slider moved while muted
                if isMuted && newValue > 0 {
                    onMuteToggle()
                }
            }
            .scrollWheelStep($sliderValue, in: 0.0...1.0)

            // Editable volume percentage
            EditablePercentage(
                percentage: Binding(
                    get: { Int(round(sliderValue * 100)) },
                    set: { sliderValue = Double($0) / 100.0 }
                ),
                range: 0...100,
                isRowFocused: isFocused
            )

            if let onEQToggle {
                eqButton(action: onEQToggle)
            }
        }
        .frame(height: DesignTokens.Dimensions.rowContentHeight)
    }

    // MARK: - EQ Button

    private var eqButtonColor: Color {
        if isEQExpanded || isEQOn { return DesignTokens.Colors.accentPrimary }
        return isEQButtonHovered ? DesignTokens.Colors.interactiveHover : DesignTokens.Colors.interactiveDefault
    }

    /// Opens the input EQ, matching the app rows' EQ button. Tinted while the EQ is on.
    private func eqButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Image(systemName: "slider.vertical.3")
                    .opacity(isEQExpanded ? 0 : 1)
                    .rotationEffect(.degrees(isEQExpanded ? 90 : 0))
                Image(systemName: "xmark")
                    .opacity(isEQExpanded ? 1 : 0)
                    .rotationEffect(.degrees(isEQExpanded ? 0 : -90))
            }
            .font(.system(size: 12))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(eqButtonColor)
            .frame(
                minWidth: DesignTokens.Dimensions.minTouchTarget,
                minHeight: DesignTokens.Dimensions.minTouchTarget
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isEQExpanded ? "Close Microphone Equalizer" : "Microphone Equalizer")
        .help(isEQExpanded ? "Close Microphone Equalizer" : (isEQOn ? "Microphone Equalizer (on)" : "Microphone Equalizer"))
        .onHover { isEQButtonHovered = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isEQExpanded)
        .animation(DesignTokens.Animation.hover, value: isEQButtonHovered)
    }
}

// MARK: - Previews

#Preview("Input Device Row - Default") {
    PreviewContainer {
        VStack(spacing: 0) {
            InputDeviceRow(
                device: AudioDevice(
                    id: 1,
                    uid: "built-in-mic",
                    name: "MacBook Pro Microphone",
                    icon: nil,
                    supportsAutoEQ: false
                ),
                isDefault: true,
                volume: 0.75,
                isMuted: false,
                onSetDefault: {},
                onVolumeChange: { _ in },
                onMuteToggle: {}
            )

            InputDeviceRow(
                device: AudioDevice(
                    id: 2,
                    uid: "usb-mic",
                    name: "Blue Yeti",
                    icon: nil,
                    supportsAutoEQ: false
                ),
                isDefault: false,
                volume: 1.0,
                isMuted: false,
                onSetDefault: {},
                onVolumeChange: { _ in },
                onMuteToggle: {}
            )

            InputDeviceRow(
                device: AudioDevice(
                    id: 3,
                    uid: "airpods-mic",
                    name: "AirPods Pro",
                    icon: nil,
                    supportsAutoEQ: false
                ),
                isDefault: false,
                volume: 0.5,
                isMuted: true,
                onSetDefault: {},
                onVolumeChange: { _ in },
                onMuteToggle: {}
            )
        }
    }
}
