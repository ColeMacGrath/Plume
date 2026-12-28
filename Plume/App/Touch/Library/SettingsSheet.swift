import SwiftUI

/// Every preference in one place, like Settings on the Mac.
struct SettingsSheet: View {
    /// The window.
    let stage: Stage
    /// The state of iCloud sync.
    let sync: SyncModel
    /// Settings pages opened directly from the menu bar.
    @State var path: [SettingsPage]
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    @AppStorage("googlePhraseSuggestions") private var suggests: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section { SplitGapToggle() }
                if stage.canUseMac || stage.window.rail != nil {
                    Section {
                        LayoutCard(stage: stage).listRowInsets(EdgeInsets())
                    } header: {
                        // On iPad the card’s own title already says it.
                        if stage.window.rail != nil { Text("Layout") }
                    }
                }
                #if PLUME_WEB_BROWSER
                    Section {
                        Button("Default browser app") {
                            if let url = URL(string: UIApplication.openDefaultApplicationsSettingsURLString) {
                                openURL(url)
                            }
                        }
                    } footer: {
                        Text("Choose in the system’s settings which browser opens links.")
                    }
                #endif
                SyncView(model: sync)
                SearchSettings()
                if supportsMultipleWindows { ShortcutSettings(model: stage.settings) }
                Section {
                    Toggle(
                        "Google suggestions",
                        isOn: Binding {
                            suggests == true
                        } set: {
                            suggests = $0
                        })
                } footer: {
                    Text(
                        "Sends what you type in the address field to Google, and only when Google is the default. Never in private browsing."
                    )
                }
                Section {
                    NavigationLink("Site permissions", value: SettingsPage.permissions)
                } header: {
                    Text("Privacy")
                }
                HardeningSettings(
                    preferences: stage.settings.privateHardening,
                    space: stage.browser.space.isPrivate ? nil : stage.browser.sessions.hardening?.scope,
                    name: stage.browser.space.name)
                Section {
                    NavigationLink("Link rules", value: SettingsPage.links)
                } footer: {
                    Text("Links without a rule open in a new tab in the current space.")
                }
                Section {
                    Picker("Archive sleeping tabs after", selection: $archiveDays) { ArchiveChoices() }
                } footer: {
                    Text("Applies to all ordinary spaces. Restore tabs from Library → Archived tabs.")
                }
                Section {
                    LabeledContent(
                        "Version",
                        value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    WebsiteLinks(open: open)
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .permissions: SitePermissions(sessions: stage.browser.sessions)
                case .links: LinkRulesList(sessions: stage.browser.root)
                }
            }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
        }
    }

    /// Closes Settings and shows the page, unless the space has no room for another tab.
    private func open(_ address: WebAddress) -> Bool {
        guard stage.canVisit else { return false }
        dismiss()
        stage.visit(address)
        return true
    }
}
