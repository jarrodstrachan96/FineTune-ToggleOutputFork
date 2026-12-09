// FineTune/Audio/InputEQ/InputEQRouter.swift
import AppKit
import AudioToolbox
import AVFoundation
import Observation
import os

/// Decides the input EQ's routing.
///
/// - **Routing:** when the EQ is on for the selected microphone, FineTune makes
///   FinerTune Mic the Mac's default input, so apps that follow the default get the
///   EQ'd audio. FineTune still shows (and reports internally) the real microphone
///   as the selected input, so device priority and "lock input device" keep working.
///   Turning the EQ off switches the default input back to the real microphone.
/// - **Capture:** the microphone is only opened while some app is recording from
///   FinerTune Mic, so the mic-in-use indicator isn't on all the time.
@MainActor
@Observable
final class InputEQRouter {
    private let logger = Logger(subsystem: "com.finetuneapp.FinerTune", category: "InputEQRouter")

    private let settingsManager: SettingsManager
    private let deviceMonitor: any AudioDeviceProviding
    private let volumeMonitor: DeviceVolumeMonitor

    /// The driver's install state (refreshed when devices change).
    private(set) var installState: FinerTuneMicDriver.InstallState = .notInstalled
    private(set) var isInstalling = false
    /// An app is recording from FinerTune Mic and the EQ'd microphone is flowing.
    private(set) var isCapturing = false
    /// The last problem to show in the EQ panel, if any.
    private(set) var lastError: String?
    /// FinerTune Mic is the Mac's default input.
    private(set) var isRouting = false
    /// Microphone permission (FineTune must read the real mic to feed FinerTune Mic).
    private(set) var microphoneAccess: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    @ObservationIgnored private var controller: InputEQController?
    @ObservationIgnored private var micID: AudioDeviceID?
    @ObservationIgnored private var runningListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var runningListenerDeviceID: AudioDeviceID?
    @ObservationIgnored private var deviceListListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var defaultInputListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var sourceRateListener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var sourceRateListenerDeviceID: AudioDeviceID?
    @ObservationIgnored private var started = false

    init(settingsManager: SettingsManager, deviceMonitor: any AudioDeviceProviding, volumeMonitor: DeviceVolumeMonitor) {
        self.settingsManager = settingsManager
        self.deviceMonitor = deviceMonitor
        self.volumeMonitor = volumeMonitor
    }

    func start() {
        guard !started else { return }
        started = true
        volumeMonitor.inputAlias = self

        var address = Self.address(kAudioHardwarePropertyDevices)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
            deviceListListener = block
        }

        // After FineTune's own default-input handling has run, keep FinerTune Mic in
        // place if the newly selected microphone has its EQ on.
        var defaultAddress = Self.address(kAudioHardwarePropertyDefaultInputDevice)
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.applyRouting(unrouteIfOff: false) }
            }
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &defaultAddress, .main, defaultBlock
        ) == noErr {
            defaultInputListener = defaultBlock
        }

        devicesChanged()
        applyRouting(unrouteIfOff: false)
        // Report the real microphone now that the alias is in place.
        volumeMonitor.refreshDefaultInputAlias()
    }

    // MARK: - Per-microphone settings

    func eqSettings(for deviceUID: String) -> EQSettings {
        settingsManager.getInputEQSettings(for: deviceUID)
    }

    func setEQSettings(_ settings: EQSettings, for deviceUID: String) {
        let wasEnabled = eqSettings(for: deviceUID).isEnabled
        settingsManager.setInputEQSettings(settings, for: deviceUID)
        if controller?.sourceUID == deviceUID {
            controller?.updateSettings(settings)
        }
        if settings.isEnabled != wasEnabled {
            if settings.isEnabled { requestMicrophoneAccessIfNeeded() }
            applyRouting(unrouteIfOff: true)
        }
    }

    /// Whether the EQ is on and taking effect for this microphone (it's selected and FinerTune Mic is the default).
    func isEQActive(for deviceUID: String) -> Bool {
        eqSettings(for: deviceUID).isEnabled && isRouting && sourceUID == deviceUID
    }

    // MARK: - Driver install

    var isDriverReady: Bool {
        installState == .installed || installState == .updateAvailable
    }

    /// Installs (or updates) the driver, then relaunches FineTune because restarting
    /// Core Audio invalidates every audio object FineTune holds.
    func installDriver() async {
        guard !isInstalling else { return }
        isInstalling = true
        lastError = nil
        defer { isInstalling = false }
        do {
            try await FinerTuneMicDriver.install()
            // Give coreaudiod a moment to come back before relaunching.
            try? await Task.sleep(for: .seconds(2))
            if !AppRelauncher.relaunch() {
                lastError = "FinerTune Mic was installed. Quit and reopen FinerTune to start using it."
            }
        } catch FinerTuneMicDriver.InstallError.cancelled {
            // User dismissed the password prompt; nothing to report.
        } catch {
            lastError = error.localizedDescription
        }
    }

    func uninstallDriver() async {
        guard !isInstalling else { return }
        isInstalling = true
        lastError = nil
        defer { isInstalling = false }
        stopCapture()
        restoreRealDefaultInput()
        do {
            try await FinerTuneMicDriver.uninstall()
            try? await Task.sleep(for: .seconds(2))
            AppRelauncher.relaunch()
        } catch FinerTuneMicDriver.InstallError.cancelled {
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Microphone permission

    func requestMicrophoneAccessIfNeeded() {
        microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
        guard microphoneAccess == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            Task { @MainActor in
                self?.microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
                self?.updateCapture()
            }
        }
    }

    func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Routing

    /// The real microphone FinerTune Mic is fed from.
    var sourceUID: String? {
        settingsManager.inputEQSourceUID
    }

    private func refreshIsRouting() {
        let routing: Bool
        if let micID, let systemDefault = try? AudioDeviceID.readDefaultInputDevice() {
            routing = systemDefault == micID
        } else {
            routing = false
        }
        if routing != isRouting { isRouting = routing }
    }

    /// Puts FinerTune Mic in or out of the default-input slot to match the selected
    /// microphone's EQ switch. `unrouteIfOff` is false at launch, so a FinerTune Mic the
    /// user chose themselves (in System Settings) is left alone.
    private func applyRouting(unrouteIfOff: Bool) {
        defer {
            refreshIsRouting()
            updateCapture()
        }
        guard let micID, isDriverReady else { return }
        guard let systemDefault = try? AudioDeviceID.readDefaultInputDevice() else { return }

        if systemDefault != micID, let realUID = try? systemDefault.readDeviceUID() {
            settingsManager.setInputEQSourceUID(realUID)
        }
        guard let source = sourceUID else { return }
        let wantsRoute = eqSettings(for: source).isEnabled

        if wantsRoute, systemDefault != micID {
            setSystemDefaultInput(micID)
            logger.info("Default input → FinerTune Mic (EQ on for \(source, privacy: .public))")
        } else if !wantsRoute, unrouteIfOff, systemDefault == micID {
            restoreRealDefaultInput()
        }
    }

    /// Puts the real microphone back as the default input (EQ turned off, or FineTune quitting).
    func restoreRealDefaultInput() {
        guard let micID, let systemDefault = try? AudioDeviceID.readDefaultInputDevice(),
              systemDefault == micID else { return }
        let source = sourceUID.flatMap { deviceMonitor.inputDevice(for: $0)?.id }
            ?? deviceMonitor.inputDevices.first { $0.id.readTransportType() == .builtIn }?.id
            ?? deviceMonitor.inputDevices.first?.id
        guard let source else { return }
        setSystemDefaultInput(source)
        refreshIsRouting()
        logger.info("Default input → real microphone")
    }

    /// Call when FineTune quits: FinerTune Mic is silent without FineTune, so give apps the real mic.
    func prepareForQuit() {
        stopCapture()
        restoreRealDefaultInput()
    }

    private func setSystemDefaultInput(_ deviceID: AudioDeviceID) {
        do {
            try AudioDeviceID.setDefaultInputDevice(deviceID)
        } catch {
            logger.error("Couldn't set the default input: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Capture

    /// Opens the microphone while an app records from FinerTune Mic, and closes it afterwards.
    private func updateCapture() {
        let source = currentCaptureSourceUID()
        let wanted = isDriverReady && micIsRecording() && source != nil
            && microphoneAccess != .denied && microphoneAccess != .restricted

        guard wanted, let source else {
            stopCapture()
            return
        }
        if let controller, controller.sourceUID == source, controller.isRunning { return }
        stopCapture()

        let newController = InputEQController(sourceUID: source)
        do {
            try newController.start(settings: eqSettings(for: source))
            controller = newController
            isCapturing = true
            lastError = nil
            watchSourceRate(source)
        } catch {
            lastError = "FinerTune Mic couldn't use the microphone: \(error.localizedDescription)"
            logger.error("\(self.lastError ?? "", privacy: .public)")
        }
    }

    private func stopCapture() {
        controller?.stop()
        controller = nil
        isCapturing = false
        unwatchSourceRate()
    }

    /// The microphone to feed FinerTune Mic from: the remembered source while FinerTune Mic
    /// is the default input, otherwise the current default input.
    private func currentCaptureSourceUID() -> String? {
        refreshIsRouting()
        if isRouting {
            if let source = sourceUID, deviceMonitor.inputDevice(for: source) != nil { return source }
            return deviceMonitor.inputDevices.first { $0.id.readTransportType() == .builtIn }?.uid
                ?? deviceMonitor.inputDevices.first?.uid
        }
        return volumeMonitor.defaultInputDeviceUID.flatMap { deviceMonitor.inputDevice(for: $0)?.uid }
    }

    private func micIsRecording() -> Bool {
        guard let micID else { return false }
        if let somewhere = try? micID.readBool(kAudioDevicePropertyDeviceIsRunningSomewhere), somewhere { return true }
        return (try? micID.readBool(kAudioDevicePropertyDeviceIsRunning)) ?? false
    }

    // MARK: - Device changes

    private func devicesChanged() {
        installState = FinerTuneMicDriver.installState()
        let newMicID = FinerTuneMicDriver.micDeviceID()
        if newMicID != micID {
            micID = newMicID
            watchMicRunning(newMicID)
        }
        refreshIsRouting()
        if !isDriverReady { stopCapture() }
        // The source may have gone away (unplugged); capture picks the replacement.
        if let controller, deviceMonitor.inputDevice(for: controller.sourceUID) == nil {
            stopCapture()
        }
        updateCapture()
    }

    private func watchMicRunning(_ deviceID: AudioDeviceID?) {
        if let old = runningListenerDeviceID, let block = runningListener {
            for selector in [kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioDevicePropertyDeviceIsRunning] {
                var address = Self.address(selector)
                AudioObjectRemovePropertyListenerBlock(old, &address, .main, block)
            }
        }
        runningListener = nil
        runningListenerDeviceID = nil
        guard let deviceID else { return }

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateCapture() }
        }
        for selector in [kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioDevicePropertyDeviceIsRunning] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, block)
        }
        runningListener = block
        runningListenerDeviceID = deviceID
    }

    /// Rebuilds the route when the microphone's sample rate changes.
    private func watchSourceRate(_ sourceUID: String) {
        unwatchSourceRate()
        guard let deviceID = deviceMonitor.inputDevice(for: sourceUID)?.id else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.controller != nil else { return }
                self.stopCapture()
                self.updateCapture()
            }
        }
        var address = Self.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, block) == noErr {
            sourceRateListener = block
            sourceRateListenerDeviceID = deviceID
        }
    }

    private func unwatchSourceRate() {
        if let deviceID = sourceRateListenerDeviceID, let block = sourceRateListener {
            var address = Self.address(kAudioDevicePropertyNominalSampleRate)
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, .main, block)
        }
        sourceRateListener = nil
        sourceRateListenerDeviceID = nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}

// MARK: - Default input alias

/// Lets DeviceVolumeMonitor report the real microphone, not FinerTune Mic, as the
/// default input while FinerTune Mic is standing in for it.
@MainActor
protocol InputDefaultAliasing: AnyObject {
    /// The real microphone to report when `systemDefault` is FinerTune Mic; nil to report it as is.
    func aliasedDefaultInput(for systemDefault: AudioDeviceID) -> (id: AudioDeviceID, uid: String)?
    /// Called when FineTune selects `deviceID` as the input. Returns true when handled
    /// by changing FinerTune Mic's source instead of the system default.
    func redirectDefaultInput(to deviceID: AudioDeviceID) -> Bool
}

extension InputEQRouter: InputDefaultAliasing {
    func aliasedDefaultInput(for systemDefault: AudioDeviceID) -> (id: AudioDeviceID, uid: String)? {
        guard let micID, systemDefault == micID, let source = sourceUID,
              let device = deviceMonitor.inputDevice(for: source) else { return nil }
        return (device.id, device.uid)
    }

    func redirectDefaultInput(to deviceID: AudioDeviceID) -> Bool {
        refreshIsRouting()
        guard let micID, deviceID != micID, isRouting,
              let uid = try? deviceID.readDeviceUID(),
              !FinerTuneMicDriver.isDriverDevice(uid: uid) else { return false }
        settingsManager.setInputEQSourceUID(uid)
        guard eqSettings(for: uid).isEnabled else {
            // The new mic has no EQ: let the caller make it the real default input.
            return false
        }
        // Keep FinerTune Mic as the default and feed it from the new microphone.
        stopCapture()
        updateCapture()
        return true
    }
}
