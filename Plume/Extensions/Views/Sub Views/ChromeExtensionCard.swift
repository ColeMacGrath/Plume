import SwiftUI

/// Shows one Chrome extension with its switches, keys, access, settings and removal.
struct ChromeExtensionCard: View {
    /// The installed extension.
    let item: ChromeStore.Item
    /// The app’s installer.
    let store: ChromeStore
    /// Opens the extension’s own settings in the browser window, and reports whether it could.
    let openSettings: (ChromeExtension) -> Bool
    /// Downloads a newer version that asks for more access, so the person can review it.
    var review: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var pending: ChromeChange?
    @State private var removing = false
    @State private var showsAccess = false
    @State private var showsKeys = false
    @State private var problem: LocalizedStringKey?
    @Environment(\.plumeTheme) private var theme

    private var working: Bool { removing || store.changing.contains(item.id) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Theme.inset) {
                HStack(spacing: Theme.inset) {
                    ChromeIcon(data: item.icon)
                    VStack(alignment: .leading) {
                        Text(verbatim: item.details.name).font(.headline)
                        Text(status).font(.callout).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    if working { ProgressView().controlSize(.small).accessibilityLabel("Applying…") }
                    if item.details.options != nil, item.choice.enabled {
                        Button("Settings") {
                            if openSettings(item.current) {
                                dismiss()
                            } else {
                                problem = "Open a browser window in this space first."
                            }
                        }
                    }
                    if item.offer != nil, item.choice.enabled, item.withdrawal == nil {
                        Button("Review Update…") { review() }
                            .disabled(store.phase != .idle)
                            .accessibilityIdentifier("reviewChromeUpdate")
                    }
                    Button("Remove…") { request(.remove) }
                    // The visible word stays, because a hidden label confuses assistive apps here.
                    Toggle(isOn: Binding(get: { item.choice.enabled }, set: { request($0 ? .enable : .disable) })) {
                        Text("On").accessibilityHidden(true)
                    }
                    .accessibilityLabel(Text("“\(item.details.name)” on"))
                    .toggleStyle(.switch)
                    .disabled(item.withdrawal == .harmful || item.removing)
                    .accessibilityIdentifier("chromeExtensionOn")
                }
                if let problem { Text(problem).foregroundStyle(theme.muted) }
                if item.choice.enabled { switches }
                DisclosureGroup(isExpanded: $showsAccess) {
                    ChromeAccess(details: item.current)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Theme.gap)
                    if !item.choice.permissions.isEmpty || !item.choice.origins.isEmpty {
                        Button("Take Back Extra Access…") { request(.takeBack) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    title("Access", $showsAccess)
                }
                if item.choice.enabled, !item.details.commands.isEmpty {
                    DisclosureGroup(isExpanded: $showsKeys) {
                        ChromeKeys(item: item, store: store).padding(.top, Theme.gap)
                    } label: {
                        title("Keyboard shortcuts", $showsKeys)
                    }
                }
            }
            .disabled(working)
            .padding(Theme.inset)
        }
        .confirmationDialog(
            pending?.title(item.details.name) ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { change in
            Button(change.action, role: change.destructive ? .destructive : nil) { apply(change) }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.explanation)
        }
    }

    // The whole title opens a section, not only its small arrow.
    private func title(_ text: LocalizedStringKey, _ expanded: Binding<Bool>) -> some View {
        Text(text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { expanded.wrappedValue.toggle() }
    }

    private var status: LocalizedStringKey {
        if item.removing { return "Off. Plume hasn’t finished removing it. Choose Remove again." }
        if item.withdrawal == .harmful { return "Off. The Chrome Web Store says it can harm you." }
        if !item.choice.enabled {
            return item.withdrawal == nil ? "Off" : "Off. The Chrome Web Store no longer offers it."
        }
        if store.missing.contains(item.id) {
            return "Chromium couldn’t load this extension. Add it again from the store."
        }
        if item.withdrawal != nil {
            return "Version \(item.details.version), without updates. The Chrome Web Store no longer offers it."
        }
        if item.offer != nil { return "Version \(item.details.version). A newer one asks for more access." }
        return item.next == nil ? "Version \(item.details.version)" : "Updates when Chromium next starts"
    }

    @ViewBuilder private var switches: some View {
        Toggle(
            "Show beside the puzzle piece",
            isOn: Binding(get: { item.choice.pinned }, set: { store.setPinned(item.id, $0) }))
        if item.details.wantsUserScripts {
            Toggle(
                isOn: Binding(get: { item.choice.userScripts }, set: { request($0 ? .allowScripts : .stopScripts) })
            ) {
                Text("Allow User Scripts")
                Text("Lets it run scripts that you add and no store has checked. Off unless you turn it on here.")
                    .foregroundStyle(theme.muted)
            }
            .accessibilityIdentifier("allowUserScripts")
        }
    }

    // Nothing to reload means nothing to warn about, except for what is itself a risk.
    private func request(_ change: ChromeChange) {
        problem = nil
        if change.alwaysAsks || ChromiumEngine.shared.hasPages { pending = change } else { apply(change) }
    }

    private func apply(_ change: ChromeChange) {
        Task {
            do {
                switch change {
                case .enable: try await store.setEnabled(item.id, true)
                case .disable: try await store.setEnabled(item.id, false)
                case .allowScripts: try await store.setUserScripts(item.id, true)
                case .stopScripts: try await store.setUserScripts(item.id, false)
                case .takeBack: try await store.setAccess(item.id, permissions: [], origins: [])
                case .remove:
                    removing = true
                    defer { removing = false }
                    guard await store.remove(item.id) else { throw ChromeStore.Refusal.storage }
                }
            } catch ChromeStore.Refusal.full {
                problem = ChromeInstallView.explanation(.full)
            } catch {
                // An unfinished removal has its own words above.
                guard store.items.first(where: { $0.id == item.id })?.removing != true else { return }
                problem = "Chromium couldn’t save this change, so nothing changed. Try again."
            }
        }
    }
}
