import AppKit
import SwiftUI

/// Presents signed release details and next actions without exposing transport errors or page data.
struct UpdatePanel: View {
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Current stage of the shared check.
    let status: BrowserUpdates.Status
    /// A previous handoff whose target build did not start.
    let unfinished: Int?
    /// Whether the feed is too old to show that nothing newer exists.
    var outdated = false
    /// Whether the running copy has a serious security problem that a later release corrects.
    var critical = false
    /// Requests normal quit and reopening of this build only after the installer succeeds.
    var restart: (UpdateManifest) -> Void = { _ in }
    @State private var confirming = false

    /// Starts a fresh check under the same network policy.
    let check: () -> Void

    private var title: LocalizedStringResource {
        switch status {
        case .checking: "Checking for updates…"
        case .current: outdated ? "No newer version confirmed" : "Plume is up to date"
        case .downloading: "Downloading update"
        case .verifying: "Verifying update…"
        case .ready: critical ? "Security update ready" : "Update ready to install"
        case .failed(.local): "Updates unavailable in this build"
        case .failed(.location): "Move Plume to Applications"
        case .failed(.policy): "Updates paused"
        case .failed(.network): "Couldn’t reach GitHub"
        case .failed(.verification): "Couldn’t verify the update"
        case .failed(.storage): "Couldn’t save the update"
        }
    }

    private var symbol: String {
        switch status {
        case .current: outdated ? "clock.badge.exclamationmark" : "checkmark.circle.fill"
        case .ready: critical ? "exclamationmark.shield.fill" : "checkmark.seal.fill"
        case .downloading: "arrow.down.circle"
        case .failed(.network): "wifi.exclamationmark"
        case .failed(.local), .failed(.location): "info.circle"
        case .failed: "exclamationmark.triangle"
        case .checking, .verifying: "arrow.triangle.2.circlepath"
        }
    }

    var body: some View {
        VStack(spacing: Theme.inset) {
            HStack(spacing: Theme.gap) {
                if status == .checking || verifying {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: symbol).foregroundStyle(theme.accent).accessibilityHidden(true)
                }
                Text(title).font(Theme.questionTitle).accessibilityIdentifier("about-status")
            }
            if let unfinished {
                Text(
                    "Build \(String(unfinished)) didn’t install last time. Make sure you can replace Plume in Applications."
                )
            }
            if critical, status != .current {
                Text("The version you’re using has a serious security problem that this update fixes.")
                    .accessibilityIdentifier("about-critical")
            }
            switch status {
            case .checking: EmptyView()
            case .current:
                Button("Check for Updates", action: check)
            case .downloading(let release, let percent):
                HStack {
                    Text(release.displayName)
                    Spacer()
                    Text(Double(percent) / 100, format: .percent).monospacedDigit()
                }
                ProgressView(value: Double(percent), total: 100)
                    .accessibilityLabel("Download progress")
                    .animation(reduceMotion ? nil : .linear(duration: Theme.loadStep), value: percent)
            case .verifying(let release):
                Text(release.displayName)
            case .ready(let release):
                Text(release.displayName).fontWeight(.medium)
                Button("Update and Restart…") { confirming = true }
                    .prominent()
                    .alert("Restart Plume to update?", isPresented: $confirming) {
                        Button("Cancel", role: .cancel) {}
                        Button("Update and Restart") { restart(release) }
                    } message: {
                        Text("Plume will quit and reopen after the update installs. Finish any forms and calls first.")
                    }
                    .onChange(of: release) { confirming = false }
            case .failed(let issue):
                Text(issue.recovery)
                if issue != .local && issue != .location {
                    Button("Try Again", action: check)
                }
            }
        }
        .font(.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.indent)
        .frame(maxWidth: .infinity, minHeight: Theme.messageHeight + Theme.row)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.fade), value: symbol)
    }

    private var verifying: Bool {
        if case .verifying = status { return true }
        return false
    }
}

extension BrowserUpdates.Issue {
    fileprivate var recovery: LocalizedStringResource {
        switch self {
        case .local: "Automatic updates require a signed Plume release from GitHub."
        case .location: "Quit, move Plume.app into Applications, then open it there."
        case .policy: "Plume can’t check for updates while proxy rules are active or unavailable."
        case .network: "Check your connection and try again on an unrestricted network."
        case .verification: "Plume kept your current copy. Try again later."
        case .storage: "Check your available disk space and try again."
        }
    }
}

extension UpdateManifest {
    fileprivate var displayName: LocalizedStringResource {
        if let version = release ?? version { return "Version \(version) · Build \(String(build))" }
        return "Build \(String(build))"
    }
}

#if DEBUG
    #Preview("Current") {
        UpdatePanel(status: .current, unfinished: nil) {}.frame(width: Theme.question)
    }

    #Preview("Old feed") {
        UpdatePanel(status: .current, unfinished: nil, outdated: true) {}.frame(width: Theme.question)
    }

    #Preview("Security problem, offline") {
        UpdatePanel(status: .failed(.network), unfinished: nil, critical: true) {}.frame(width: Theme.question)
    }

    #Preview("Offline") {
        UpdatePanel(status: .failed(.network), unfinished: 123456789) {}.frame(width: Theme.question)
    }

    #Preview("Checking") {
        UpdatePanel(status: .checking, unfinished: nil) {}.frame(width: Theme.question)
    }
#endif
