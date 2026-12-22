import SwiftUI

/// Explains one verified manifest before any part of it can run.
struct ExtensionCard: View {
    /// The installed extension, unverified until its state is reviewed or loaded.
    let addon: BrowserAddon
    /// The selected space's installer.
    let host: ExtensionHost?
    /// The last result of validation for this provider.
    let state: AddonState
    /// Asks the app to select the provider’s settings tab.
    let openSettings: (BrowserAddon, ExtensionHost) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var openingSettings = false
    @State private var settingsFailed = false
    @State private var request: UUID?
    @State private var consent: ExtensionRights?
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Theme.inset) {
                HStack(spacing: Theme.inset) {
                    ExtensionIcon(application: addon.application)
                    VStack(alignment: .leading) {
                        Text(verbatim: addon.name).font(.headline)
                        // A copied name is easy to make. The identifier and team belong to one developer.
                        if case .review = state {
                            Text(verbatim: addon.applicationID + " · " + addon.developer)
                                .font(.callout).foregroundStyle(theme.muted).textSelection(.enabled)
                        }
                    }
                    Spacer()
                    switch state {
                    case .off, .failed, .waiting, .unsupported:
                        Button("Review access") { inspect(nil) }
                            .disabled(host?.busy != false)
                    case .inspecting:
                        ProgressView("Checking signature…").controlSize(.small)
                    case .loaded:
                        if let host, host.hasOptions(addon) {
                            if openingSettings { ProgressView().controlSize(.small) }
                            Button("Settings") {
                                settingsFailed = false
                                openingSettings = true
                            }
                            .accessibilityIdentifier("extensionSettings-" + addon.record)
                            .disabled(openingSettings)
                        }
                        Button("Turn off") { Task { await host?.disable(addon) } }
                    case .review, .restart:
                        EmptyView()
                    }
                }
                if settingsFailed, case .loaded = state {
                    Text("This page couldn’t open.").foregroundStyle(theme.muted)
                }
                switch state {
                case .review(let rights), .loaded(let rights):
                    Divider()
                    ForEach(rights.permissions, id: \.self) { name in
                        Label(description(name), systemImage: "checkmark.shield")
                    }
                    if !rights.sites.isEmpty {
                        Label("Read and change pages on", systemImage: "globe")
                        ForEach(rights.sites, id: \.self) { site in
                            if site == "<all_urls>" || site == "*://*/*" {
                                Text("All websites").bold()
                            } else {
                                Text(verbatim: site).font(.body.monospaced()).textSelection(.enabled)
                            }
                        }
                        .padding(.leading, Theme.margin)
                    }
                    if case .review = state {
                        HStack {
                            Button("Cancel") { Task { await host?.disable(addon) } }
                            Button("Allow in this space") { inspect(rights) }
                                .buttonStyle(.glassProminent)
                        }
                        .disabled(host?.busy != false)
                        .padding(.top, Theme.gap)
                    }
                case .unsupported(let names):
                    Text("Plume can’t run this extension because it needs access Plume doesn’t offer.")
                    ForEach(names, id: \.self) { name in
                        Text(verbatim: name).font(.body.monospaced()).textSelection(.enabled)
                    }
                case .failed:
                    Text("Couldn’t verify or start this extension. Check the app in Applications.")
                    Button("Forget access") { Task { await host?.disable(addon) } }
                case .restart:
                    Text("Quit Plume now. The extension may still be running.")
                case .waiting:
                    Text("Waiting for the page to settle.")
                case .off, .inspecting:
                    EmptyView()
                }
            }
            .padding(Theme.inset)
        }
        .task(id: openingSettings) {
            guard openingSettings, let host else { return }
            let opened = await openSettings(addon, host)
            guard !Task.isCancelled else { return }
            openingSettings = false
            if opened { dismiss() } else { settingsFailed = true }
        }
        .task(id: request) {
            if request != nil { await host?.inspect(addon, consent: consent) }
        }
    }

    private func inspect(_ rights: ExtensionRights?) {
        consent = rights
        request = UUID()
    }

    private func description(_ permission: String) -> LocalizedStringKey {
        switch permission {
        case "activeTab": "Access the current tab when you use its button"
        case "alarms": "Schedule background work"
        case "declarativeNetRequest": "Block or redirect network requests"
        case "declarativeNetRequestWithHostAccess": "Change network requests on allowed sites"
        case "scripting": "Run scripts on allowed pages"
        case "storage": "Keep extension settings on this Mac"
        case "unlimitedStorage": "Store data without the usual size limit"
        default: "Unsupported permission"
        }
    }
}
