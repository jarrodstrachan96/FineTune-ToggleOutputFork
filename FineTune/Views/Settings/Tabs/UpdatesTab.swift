// FineTune/Views/Settings/Tabs/UpdatesTab.swift
import SwiftUI

@MainActor
struct UpdatesTab: View {
    @ObservedObject var updateManager: UpdateManager

    private var lastCheckDescription: String {
        let version = UpdateManager.currentVersion.description
        if let date = updateManager.lastChecked {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            return "Version \(version) · checked \(formatter.localizedString(for: date, relativeTo: .now))"
        }
        return "Version \(version) · Never checked"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection("Software Updates") {
                    SettingsRow(
                        "Update automatically",
                        description: "Check once a day and install new versions of this build in the background. When off, FinerTune only checks when you ask."
                    ) {
                        Toggle("", isOn: $updateManager.automaticUpdates)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                    SettingsRowDivider()
                    SettingsRow("Current version", description: lastCheckDescription) {
                        Button("Check Now") {
                            Task { await updateManager.check() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(updateManager.isBusy)
                    }
                    if let status = statusRow {
                        SettingsRowDivider()
                        status
                    }
                }

                Text("Updates come from this build's GitHub releases (github.com/\(UpdateManager.repository)), not from the official FineTune, so an official release won't replace the Toggle Output Device and input EQ features.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    /// The result of the last check or install, if there's anything to show.
    private var statusRow: AnyView? {
        switch updateManager.state {
        case .idle:
            nil
        case .checking:
            AnyView(SettingsRow("Checking for updates…") { ProgressView().controlSize(.small) })
        case .upToDate:
            AnyView(SettingsRow("FinerTune is up to date") {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            })
        case .available(let release):
            AnyView(SettingsRow(
                "\(release.title) is available",
                description: release.notes.isEmpty ? nil : String(release.notes.prefix(300))
            ) {
                HStack(spacing: 8) {
                    Button("Release Notes") { NSWorkspace.shared.open(release.pageURL) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Install and Relaunch") {
                        Task { await updateManager.install(release) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            })
        case .downloading(let release, let progress):
            AnyView(SettingsRow("Downloading \(release.title)…") {
                ProgressView(value: progress).frame(width: 120)
            })
        case .installing(let release):
            AnyView(SettingsRow("Installing \(release.title)…") { ProgressView().controlSize(.small) })
        case .failed(let message):
            AnyView(SettingsRow("Update failed", description: message) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            })
        }
    }
}
