import SwiftUI

/// Distinguishes the loaded document from the saved choice for the next visit.
struct ScriptControls: View {
    /// The document that owns the disclosure.
    let page: PageNavigation
    /// The space that owns the decision.
    let rules: ScriptPolicy
    /// The normalized authority shown to the user.
    let site: String

    var body: some View {
        let allowed = rules.allows(site)
        let temporary = rules.unsavedBlocks.contains(site)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: site)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(Text(verbatim: site))
                if !rules.ready {
                    Text("JavaScript is off. Site settings couldn’t load.")
                } else if temporary && rules.full {
                    Text("Site list full. This block lasts until you quit. Remove a saved block to make room.")
                } else if temporary {
                    Text("Couldn’t save. This block lasts until you quit.")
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
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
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
        .padding(12)
        .frame(maxWidth: 600)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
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
