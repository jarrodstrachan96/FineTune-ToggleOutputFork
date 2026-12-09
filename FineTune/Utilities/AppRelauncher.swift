// FineTune/Utilities/AppRelauncher.swift
import AppKit

/// Quits FineTune and opens it again once this process has exited.
@MainActor
enum AppRelauncher {
    /// Starts a helper that waits for this process to exit and then opens `app`
    /// (the running app by default), then terminates. Returns false, without
    /// quitting, if the helper couldn't be started.
    @discardableResult
    static func relaunch(at app: URL = Bundle.main.bundleURL) -> Bool {
        let pid = ProcessInfo.processInfo.processIdentifier
        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = [
            "-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$0\"", app.path,
        ]
        do {
            try relauncher.run()
        } catch {
            return false
        }
        NSApp.terminate(nil)
        return true
    }
}
