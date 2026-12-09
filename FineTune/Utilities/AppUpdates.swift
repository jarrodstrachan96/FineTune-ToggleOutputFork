// FineTune/Utilities/AppUpdates.swift
import Foundation

/// A dotted version number such as "1.9.0.2" (a leading "v", as in Git tags, is ignored).
///
/// This fork's versions add a fourth number to the upstream FineTune version it's
/// based on: 1.9.0.2 is the fork's second release on top of FineTune 1.9.0.
nonisolated struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    let components: [Int]

    init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespaces)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        // Stop at a pre-release or build suffix ("1.9.0-toggle.1", "1.2.0+5").
        let core = text.prefix { $0.isNumber || $0 == "." }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        components = parts.compactMap { $0 }
    }

    var description: String { components.map(String.init).joined(separator: ".") }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let l = index < lhs.components.count ? lhs.components[index] : 0
            let r = index < rhs.components.count ? rhs.components[index] : 0
            if l != r { return l < r }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

/// A published release, read from GitHub's "latest release" API.
nonisolated struct AppRelease: Equatable, Sendable {
    var version: AppVersion
    var tag: String
    var title: String
    var notes: String
    var pageURL: URL
    /// The zipped FineTune.app attached to the release.
    var archiveURL: URL
    var archiveSize: Int

    enum DecodeError: Error, Equatable {
        case unreadableVersion(String)
        case noAppArchive(String)
    }

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int
            let browser_download_url: URL
        }

        let tag_name: String
        let name: String?
        let body: String?
        let html_url: URL
        let assets: [Asset]
    }

    /// Parses `GET /repos/{owner}/{repo}/releases/latest`. The app archive is the asset
    /// named like "FineTune-1.9.0.2.zip" (any .zip whose name starts with "FineTune").
    static func fromGitHubJSON(_ data: Data) throws -> AppRelease {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let version = AppVersion(payload.tag_name) else {
            throw DecodeError.unreadableVersion(payload.tag_name)
        }
        guard let asset = payload.assets.first(where: {
            let name = $0.name.lowercased()
            return name.hasPrefix("finertune") && name.hasSuffix(".zip")
        }) else {
            throw DecodeError.noAppArchive(payload.tag_name)
        }
        let title = payload.name.flatMap { $0.isEmpty ? nil : $0 } ?? "FinerTune \(version)"
        return AppRelease(
            version: version, tag: payload.tag_name, title: title, notes: payload.body ?? "",
            pageURL: payload.html_url, archiveURL: asset.browser_download_url, archiveSize: asset.size
        )
    }
}

nonisolated enum UpdateSchedule {
    /// How often automatic updates check.
    static let interval: TimeInterval = 24 * 60 * 60

    static func isDue(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }
}
