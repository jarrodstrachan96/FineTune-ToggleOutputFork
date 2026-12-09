// FineTune/Utilities/UpdateManager.swift
import AppKit
import Combine
import Security
import os

/// Checks this fork's GitHub Releases for a newer FineTune and installs it in one
/// step: download the zipped app, verify it, swap it in for the running copy, and
/// relaunch. (Replaces upstream's Sparkle updater, which would install official
/// FineTune releases over this build.)
///
/// FineTune only goes online for updates when the user checks, or once a day when
/// automatic updates are on (off by default).
@MainActor
final class UpdateManager: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case downloading(AppRelease, progress: Double)
        case installing(AppRelease)
        case failed(String)
    }

    private static let logger = Logger(subsystem: "com.finetuneapp.FinerTune", category: "UpdateManager")

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date? {
        didSet { UserDefaults.standard.set(lastChecked, forKey: Self.lastCheckedKey) }
    }
    /// Check GitHub daily and install new releases without asking.
    @Published var automaticUpdates: Bool {
        didSet {
            UserDefaults.standard.set(automaticUpdates, forKey: Self.automaticKey)
            automaticUpdatesChanged()
        }
    }

    private var timer: Timer?

    private static let lastCheckedKey = "updates.lastChecked"
    private static let automaticKey = "updates.automatic"

    /// "owner/repo" whose releases are checked, from Info.plist (FineTuneReleasesRepository).
    static let repository = Bundle.main.object(forInfoDictionaryKey: "FinerTuneReleasesRepository") as? String
        ?? "jarrodstrachan96/FineTune-ToggleOutputFork"

    static var currentVersion: AppVersion {
        let string = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return AppVersion(string) ?? AppVersion("0")!
    }

    init() {
        let defaults = UserDefaults.standard
        lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date
        automaticUpdates = defaults.bool(forKey: Self.automaticKey)
        // didSet doesn't run during init, so start the schedule here.
        automaticUpdatesChanged()
    }

    private func automaticUpdatesChanged() {
        timer?.invalidate()
        timer = nil
        guard automaticUpdates else { return }
        // Check hourly whether a day has passed, which also copes with sleep.
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.automaticCheckIfDue() }
        }
        // Give launch a moment to settle first.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            self?.automaticCheckIfDue()
        }
    }

    private func automaticCheckIfDue() {
        guard automaticUpdates, UpdateSchedule.isDue(lastCheck: lastChecked) else { return }
        Task { await check(installAutomatically: true) }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    /// The newer release found by the last check, if any.
    var availableRelease: AppRelease? {
        if case .available(let release) = state { return release }
        return nil
    }

    // MARK: - Checking

    /// Looks for a newer release. With `installAutomatically`, installs it straight away.
    func check(installAutomatically: Bool = false) async {
        guard !isBusy else { return }
        state = .checking
        do {
            let release = try await fetchLatestRelease()
            lastChecked = Date()
            if release.version > Self.currentVersion {
                state = .available(release)
                if installAutomatically { await install(release) }
            } else {
                state = .upToDate
            }
        } catch {
            Self.logger.error("Update check failed: \(String(describing: error), privacy: .public)")
            // Automatic checks fail quietly; a manual check shows why.
            state = installAutomatically ? .idle : .failed(Self.describe(error))
        }
    }

    private var feedURL: URL {
        #if DEBUG
        // Testing: a local JSON file shaped like GitHub's response.
        if let feed = ProcessInfo.processInfo.environment["FINETUNE_UPDATE_FEED"], let url = URL(string: feed) {
            return url
        }
        #endif
        return URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
    }

    private func fetchLatestRelease() async throws -> AppRelease {
        var request = URLRequest(url: feedURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FinerTune/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw UpdateError.badStatus(status)
        }
        return try AppRelease.fromGitHubJSON(data)
    }

    // MARK: - Installing

    /// Downloads `release`, replaces the running app with it and relaunches.
    func install(_ release: AppRelease) async {
        guard !isBusy else { return }
        state = .downloading(release, progress: 0)
        do {
            let current = Bundle.main.bundleURL
            // A scratch folder on the same volume as the app, so the swap is a rename.
            let workFolder = try FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: current, create: true
            )
            defer { try? FileManager.default.removeItem(at: workFolder) }

            let archive = workFolder.appendingPathComponent("FinerTune.zip")
            try await download(release.archiveURL, to: archive) { [weak self] fraction in
                self?.state = .downloading(release, progress: fraction)
            }

            state = .installing(release)
            let unpacked = workFolder.appendingPathComponent("unpacked")
            try await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
            let newApp = try Self.verifiedApp(in: unpacked, expecting: release.version)
            // Downloaded by FineTune itself, so it isn't quarantined, but make sure.
            try? await Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

            do {
                _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp)
            } catch {
                throw UpdateError.cannotReplace(current.deletingLastPathComponent().path)
            }
            relaunch(at: current)
        } catch {
            Self.logger.error("Update install failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.describe(error))
        }
    }

    private func download(
        _ url: URL, to destination: URL, progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let delegate = UpdateDownloadDelegate(destination: destination) { fraction in
            Task { @MainActor in progress(fraction) }
        }
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("FinerTune/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.setContinuation(continuation)
            session.downloadTask(with: request).resume()
        }
    }

    /// The single FineTune.app in `folder`, checked to be this app at `version`
    /// with an intact signature from the same signer as the running copy.
    private static func verifiedApp(in folder: URL, expecting version: AppVersion) throws -> URL {
        let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "app" } ?? []
        guard apps.count == 1, let app = apps.first, let bundle = Bundle(url: app) else {
            throw UpdateError.invalidArchive("it doesn't contain the app")
        }
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError.invalidArchive("it contains a different app")
        }
        let bundleVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap(AppVersion.init)
        guard bundleVersion == version else {
            throw UpdateError.invalidArchive("its version doesn't match the release")
        }
        try checkSignature(of: app)
        return app
    }

    /// Checks `app`'s code signature is intact. When the running app is signed with a
    /// certificate, the new copy must also satisfy the running app's designated
    /// requirement (same signer and bundle ID). An ad-hoc signed build has no signer
    /// to compare against, so only the integrity check applies.
    private static func checkSignature(of app: URL) throws {
        var newCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &newCode) == errSecSuccess, let newCode else {
            throw UpdateError.invalidArchive("its code signature can't be read")
        }

        var requirement: SecRequirement?
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        if SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
           SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic {
            var info: CFDictionary?
            let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
            if SecCodeCopySigningInformation(selfStatic, infoFlags, &info) == errSecSuccess,
               let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [Any],
               !certificates.isEmpty {
                SecCodeCopyDesignatedRequirement(selfStatic, [], &requirement)
            }
        }

        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let status = SecStaticCodeCheckValidity(newCode, flags, requirement)
        guard status == errSecSuccess else {
            if requirement != nil, status == errSecCSReqFailed {
                throw UpdateError.invalidArchive("it isn't signed by the same developer as this copy")
            }
            throw UpdateError.invalidArchive("its code signature is damaged")
        }
    }

    /// Quits, then opens the new copy once this process has exited.
    private func relaunch(at app: URL) {
        if !AppRelauncher.relaunch(at: app) {
            state = .failed("FinerTune was updated. Quit and reopen it to finish.")
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: UpdateError.toolFailed((tool as NSString).lastPathComponent))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    // MARK: - Errors

    nonisolated enum UpdateError: Error {
        case badStatus(Int)
        case invalidArchive(String)
        case toolFailed(String)
        case cannotReplace(String)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case UpdateError.badStatus(404):
            return "No releases found at github.com/\(repository). The repository must be public."
        case UpdateError.badStatus(403), UpdateError.badStatus(429):
            return "GitHub is limiting requests right now. Try again in a little while."
        case UpdateError.badStatus(let status):
            return "GitHub returned an error (\(status))."
        case UpdateError.invalidArchive(let reason):
            return "The download couldn't be used: \(reason)."
        case UpdateError.toolFailed(let tool):
            return "Unpacking the update failed (\(tool))."
        case UpdateError.cannotReplace(let folder):
            return "FinerTune couldn't replace itself in \(folder). Move it to your Applications folder and try again."
        case AppRelease.DecodeError.noAppArchive(let tag):
            return "Release \(tag) doesn't include the app."
        case AppRelease.DecodeError.unreadableVersion(let tag):
            return "The latest release (\(tag)) doesn't have a version number."
        case let error as URLError:
            return error.code == .notConnectedToInternet ? "You're offline." : error.localizedDescription
        default:
            return error.localizedDescription
        }
    }
}

/// Reports download progress and moves the finished file into place.
private nonisolated final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destination: URL
    let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(destination: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    /// Resumes the waiting download exactly once.
    private func finish(_ result: Result<Void, Error>) {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Error>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
            finish(.failure(UpdateManager.UpdateError.badStatus(status)))
            return
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
