// FineTune/Audio/InputEQ/FinerTuneMicDriver.swift
import AudioToolbox
import Foundation
import os

/// The FinerTune Mic virtual audio driver (built from FinerTuneMic/ by
/// scripts/build-mic-driver.sh and embedded in the app's Resources).
///
/// It publishes two devices that share one loopback buffer:
/// - **FinerTune Mic** (input, visible): apps record from it.
/// - **FinerTune Mic Feed** (output, hidden): FineTune writes the EQ'd microphone into it.
nonisolated enum FinerTuneMicDriver {
    private static let logger = Logger(subsystem: "com.finetuneapp.FinerTune", category: "FinerTuneMicDriver")

    /// UID of the input device apps record from.
    static let micUID = "FinerTuneMic_UID"
    /// UID of the hidden output device FineTune feeds.
    static let feedUID = "FinerTuneMic_2_UID"

    static let installedURL = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/FinerTuneMic.driver")

    /// The driver bundled inside FineTune.app, if this build includes it.
    static var embeddedURL: URL? {
        Bundle.main.url(forResource: "FinerTuneMic", withExtension: "driver")
    }

    /// True for either of the driver's devices (they never appear in FineTune's own lists).
    static func isDriverDevice(uid: String) -> Bool {
        uid == micUID || uid == feedUID
    }

    /// The FinerTune Mic input device, if the driver is loaded.
    static func micDeviceID() -> AudioDeviceID? { deviceID(forUID: micUID) }

    /// The hidden FinerTune Mic Feed output device, if the driver is loaded.
    static func feedDeviceID() -> AudioDeviceID? { deviceID(forUID: feedUID) }

    /// Looks up a device by UID. Unlike scanning the device list, this also finds hidden devices.
    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID = uid as CFString
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { uidPointer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), uidPointer, &size, &deviceID
            )
        }
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    // MARK: - Install state

    enum InstallState: Equatable {
        /// This build doesn't include the driver (e.g. a plain Xcode run without the build phase).
        case unavailable
        case notInstalled
        /// Installed on disk, but Core Audio hasn't loaded it yet.
        case needsAudioRestart
        /// Installed, loaded, and the same version as the one in this app.
        case installed
        /// Installed and loaded, but older or newer than the one in this app.
        case updateAvailable
    }

    static func installState() -> InstallState {
        let onDisk = FileManager.default.fileExists(atPath: installedURL.path)
        let loaded = micDeviceID() != nil && feedDeviceID() != nil
        guard let embedded = embeddedURL else {
            return loaded ? .installed : .unavailable
        }
        if !onDisk { return loaded ? .needsAudioRestart : .notInstalled }
        if !loaded { return .needsAudioRestart }
        return bundleVersion(at: installedURL) == bundleVersion(at: embedded) ? .installed : .updateAvailable
    }

    private static func bundleVersion(at url: URL) -> String? {
        Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    // MARK: - Installing

    enum InstallError: LocalizedError {
        case notBundled
        case cancelled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notBundled: "This copy of FinerTune doesn't include the FinerTune Mic driver."
            case .cancelled: "Installation was cancelled."
            case .failed(let message): message
            }
        }
    }

    /// Copies the embedded driver to /Library/Audio/Plug-Ins/HAL and restarts Core Audio.
    /// macOS asks for an administrator password. Restarting Core Audio briefly stops all
    /// sound, so FineTune should relaunch afterwards.
    static func install() async throws {
        guard let source = embeddedURL else { throw InstallError.notBundled }
        let destination = installedURL.path
        let script = """
        set -e
        mkdir -p '/Library/Audio/Plug-Ins/HAL'
        rm -rf \(shellQuoted(destination))
        /usr/bin/ditto \(shellQuoted(source.path)) \(shellQuoted(destination))
        /usr/sbin/chown -R root:wheel \(shellQuoted(destination))
        /usr/bin/xattr -dr com.apple.quarantine \(shellQuoted(destination)) 2>/dev/null || true
        \(restartCoreAudio)
        """
        try await runAsAdministrator(
            script,
            prompt: "FinerTune wants to install the FinerTune Mic audio driver so other apps can use your equalized microphone."
        )
        logger.info("Installed FinerTune Mic driver")
    }

    /// Removes the driver and restarts Core Audio.
    static func uninstall() async throws {
        let script = """
        set -e
        rm -rf \(shellQuoted(installedURL.path))
        \(restartCoreAudio)
        """
        try await runAsAdministrator(script, prompt: "FinerTune wants to remove the FinerTune Mic audio driver.")
        logger.info("Removed FinerTune Mic driver")
    }

    private static let restartCoreAudio =
        "/bin/launchctl kickstart -kp system/com.apple.audio.coreaudiod >/dev/null 2>&1 || /usr/bin/killall coreaudiod"

    private static func shellQuoted(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs `script` with /bin/sh as root, after macOS's standard administrator prompt.
    /// The script travels as an argument, so it needs no AppleScript escaping.
    private static func runAsAdministrator(_ script: String, prompt: String) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "-e", "end run",
            script, prompt,
        ]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { finished in
                let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let message = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else if message.contains("-128") {
                    // errAEEventUserCanceled / "User canceled."
                    continuation.resume(throwing: InstallError.cancelled)
                } else {
                    continuation.resume(throwing: InstallError.failed(
                        message.isEmpty ? "The installer exited with status \(finished.terminationStatus)." : message
                    ))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
