// plume-allow: only UIApplication names the system’s settings for the default browser.
import SwiftUI

/// Every preference in one place, like Settings on the Mac.
struct SettingsSheet: View {
    /// The window.
    let stage: Stage
    /// The state of iCloud sync.
    let sync: SyncModel
    /// Settings pages that are open, from the first to the one on screen.
    @State private var path: [SettingsPage]
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    @AppStorage("googlePhraseSuggestions") private var suggests: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// Creates the sheet, open at the first page or at one that the menu bar chose.
    ///
    /// - Parameters:
    ///   - stage: The window.
    ///   - sync: The state of iCloud sync.
    ///   - path: The pages to open at once.
    init(stage: Stage, sync: SyncModel, path: [SettingsPage]) {
        self.stage = stage
        self.sync = sync
        _path = State(initialValue: path)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section { SplitGapToggle() }
                if stage.canUseMac || stage.window.rail != nil {
                    Section {
                        LayoutCard(stage: stage).listRowInsets(EdgeInsets())
                    } header: {
                        // On iPad the card’s own title already says it.
                        if stage.window.rail != nil { Text("Layout").muted() }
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
                        Text("Choose in the system’s settings which browser opens links.").muted()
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
                    .muted()
                }
                Section {
                    NavigationLink("Site permissions", value: SettingsPage.permissions)
                } header: {
                    Text("Privacy").muted()
                }
                HardeningSettings(
                    preferences: stage.settings.privateHardening,
                    space: stage.browser.space.isPrivate ? nil : stage.browser.sessions.hardening?.scope,
                    name: stage.browser.space.name)
                Section {
                    NavigationLink("Link rules", value: SettingsPage.links)
                } footer: {
                    Text("Links without a rule open in a new tab in the current space.").muted()
                }
                Section {
                    Picker("Archive sleeping tabs after", selection: $archiveDays) { ArchiveChoices() }
                } footer: {
                    Text("Applies to all ordinary spaces. Restore tabs from Library → Archived tabs.").muted()
                }
                Section {
                    LabeledContent("Version") {
                        Text(
                            verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                                ?? ""
                        )
                        .muted()
                    }
                    WebsiteLinks(open: open)
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .permissions:
                    let browser = stage.browser
                    SitePermissions(
                        sessions: browser.sessions,
                        coveredSpace: browser.space.isPrivate ? browser.ordinarySpace.name : nil
                    )
                    // A half-typed exception never moves on to another space.
                    .id(ObjectIdentifier(browser.sessions))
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

#if DEBUG
    #Preview {
        TouchPreview { SettingsSheet(stage: $0, sync: SyncModel(), path: []) }
    }
#endif
