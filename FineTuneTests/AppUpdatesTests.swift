// FineTuneTests/AppUpdatesTests.swift
import Testing
import Foundation
@testable import FineTune

@Suite("AppVersion")
struct AppVersionTests {
    @Test("Parses dotted versions, ignoring a leading v and suffixes")
    func parsing() {
        #expect(AppVersion("1.9.0.2")?.components == [1, 9, 0, 2])
        #expect(AppVersion("v1.9.0")?.components == [1, 9, 0])
        #expect(AppVersion("v1.9.0-toggle.1")?.components == [1, 9, 0])
        #expect(AppVersion("2")?.components == [2])
        #expect(AppVersion("") == nil)
        #expect(AppVersion("beta") == nil)
        #expect(AppVersion("1..2") == nil)
    }

    @Test("Fork revisions sort after the upstream version they're based on")
    func ordering() {
        let upstream = AppVersion("1.9.0")!
        let fork1 = AppVersion("1.9.0.1")!
        let fork2 = AppVersion("1.9.0.2")!
        let nextUpstream = AppVersion("1.10.0")!
        #expect(upstream < fork1)
        #expect(fork1 < fork2)
        #expect(fork2 < nextUpstream)
        #expect(AppVersion("1.9")! == AppVersion("1.9.0")!)
        // The first fork release was tagged v1.9.0-toggle.1 and reports 1.9.0.
        #expect(AppVersion("v1.9.0-toggle.1")! < fork2)
    }
}

@Suite("AppRelease")
struct AppReleaseTests {
    private func json(tag: String, assets: [(String, Int)]) -> Data {
        let assetJSON = assets.map {
            #"{"name":"\#($0.0)","size":\#($0.1),"browser_download_url":"https://example.com/\#($0.0)"}"#
        }.joined(separator: ",")
        return Data(#"""
        {"tag_name":"\#(tag)","name":"","body":"Notes","html_url":"https://example.com/release","assets":[\#(assetJSON)]}
        """#.utf8)
    }

    @Test("Picks the FinerTune zip and falls back to a default title")
    func parsesRelease() throws {
        let release = try AppRelease.fromGitHubJSON(json(
            tag: "v1.9.0.2",
            assets: [("Source.tar.gz", 10), ("FinerTune-1.9.0.2.zip", 1234)]
        ))
        #expect(release.version == AppVersion("1.9.0.2")!)
        #expect(release.archiveURL.lastPathComponent == "FinerTune-1.9.0.2.zip")
        #expect(release.archiveSize == 1234)
        #expect(release.title == "FinerTune 1.9.0.2")
        #expect(release.notes == "Notes")
    }

    @Test("Rejects a release without the app or a version")
    func rejectsBadReleases() {
        #expect(throws: AppRelease.DecodeError.noAppArchive("v1.9.0.2")) {
            try AppRelease.fromGitHubJSON(json(tag: "v1.9.0.2", assets: [("notes.txt", 1)]))
        }
        #expect(throws: AppRelease.DecodeError.unreadableVersion("latest")) {
            try AppRelease.fromGitHubJSON(json(tag: "latest", assets: [("FinerTune.zip", 1)]))
        }
    }
}

@Suite("UpdateSchedule")
struct UpdateScheduleTests {
    @Test("Due when never checked, after a day, or when the clock went backwards")
    func isDue() {
        let now = Date()
        #expect(UpdateSchedule.isDue(lastCheck: nil, now: now))
        #expect(!UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        #expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-UpdateSchedule.interval), now: now))
        #expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }
}
