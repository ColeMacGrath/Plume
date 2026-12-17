import SwiftUI

/// Distinguishes the loaded document from the saved choice for the next visit.
struct ScriptControls: View {
    /// The document that owns the disclosure.
    let page: PageNavigation
    /// The space that owns the decision.
    let rules: ScriptPolicy
    /// The normalized authority shown to the user.
    let site: String

    @Environment(\.plumeTheme) private var theme
    var body: some View {
        let allowed = rules.allows(site)
        let temporary = rules.unsavedBlocks.contains(site)
        VStack(alignment: .leading, spacing: Theme.space) {
            VStack(alignment: .leading, spacing: Theme.compact) {
                Text(verbatim: site)
                    .font(Theme.body.bold())
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(Text(verbatim: site))
                if !rules.ready {
                    Text("JavaScript is off. Site settings couldn’t load.")
                } else if temporary && rules.full {
                    Text("Site list full. This block lasts until you quit. Remove a saved block to make room.")
                } else if temporary {
                    Text("Couldn’t save. This block lasts until you quit.").fontWeight(.semibold)
                } else if rules.failedSite == site {
                    Text("Couldn’t save this change. Try again.")
                }
                if rules.ready && allowed != page.runningScripts {
                    if allowed {
                        Text("Reload to allow JavaScript. It’s still off on this page.")
                    } else {
                        Text("Reload to block JavaScript. It’s still on for this page.")
                    }
                } else if rules.ready && allowed {
                    Text("JavaScript is allowed in this space.")
                } else if rules.ready {
                    Text("JavaScript is blocked in this space.")
                }
            }
            .font(Theme.body.weight(.medium))
            .foregroundStyle(theme.ink)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.gap) {
                Spacer(minLength: 0)
                if temporary && !rules.full {
                    Button("Retry Save") {
                        guard page.scriptSite == site, page.showingScripts else { return }
                        rules.set(site, allow: false)
                    }
                    .disabled(rules.saving)
                }
                if rules.ready {
                    Button {
                        guard page.scriptSite == site, page.showingScripts else { return }
                        rules.set(site, allow: !allowed)
                    } label: {
                        if allowed { Text("Block JavaScript") } else { Text("Allow JavaScript") }
                    }
                    .keyboardShortcut("j", modifiers: [.command, .shift])
                    .disabled(rules.saving)
                }
                Button("Done") { page.showingScripts = false }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .buttonStyle(.glass)
        .padding(Theme.space)
        .frame(maxWidth: Theme.settings)
        .background {
            RoundedRectangle(cornerRadius: Theme.group)
                .fill(theme.surface)
                .shadow(color: theme.shadow, radius: Theme.space, y: Theme.compact)
        }
    }
}

#if DEBUG
    extension ScriptControls {
        /// Creates a simulated site with no website or storage access.
        ///
        /// - Parameters:
        ///   - site: The authority for the preview.
        ///   - available: Whether the settings loaded.
        ///   - failed: Whether the last write failed.
        /// - Returns: The native controls with in-memory settings.
        static func preview(site: String = "birds.example", available: Bool = true, failed: Bool = false) -> Self {
            let page = PageNavigation()
            let rules = ScriptPolicy.preview(available: available, failure: failed ? site : nil)
            page.scripts = rules
            page.runningScripts = available
            page.showingScripts = true
            if let url = URL(string: "https://" + site), let address = WebAddress(url) {
                page.location = .web(address, secure: true)
            }
            return Self(page: page, rules: rules, site: site)
        }
    }

    #Preview("No blocked sites") { ScriptControls.preview() }
    #Preview("Long site") { ScriptControls.preview(site: String(repeating: "notes.", count: 38) + "birds.example") }
    #Preview("Unavailable") { ScriptControls.preview(available: false) }
    #Preview("Save failed") { ScriptControls.preview(failed: true) }
#endif
