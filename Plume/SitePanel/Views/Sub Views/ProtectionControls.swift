import SwiftUI

/// Shows WebKit protections for the next load of a verified site.
struct ProtectionControls: View {
    /// The currently visible document.
    let page: PageNavigation
    /// The current store's choices.
    let policy: ProtectionPolicy
    /// The exact normalized authority.
    let site: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            #if !PLUME_STORE
                if page.fingerprintUnavailable {
                    Label(
                        "Extra tracking and fingerprint protection are unavailable on this Mac.",
                        systemImage: "exclamationmark.shield")
                } else {
                    HStack {
                        Text("Extra tracking protection")
                        Spacer()
                        Toggle("Extra tracking protection", isOn: choice(\.extraTracking))
                            .labelsHidden().accessibilityIdentifier("extra-tracking")
                    }
                    Text(
                        "Limits tracker access to forms, cookies and site data. Turn off for this session if a form fails."
                    )
                    .font(Theme.note.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Fingerprint protection")
                        Spacer()
                        Toggle("Fingerprint protection", isOn: choice(\.fingerprinting))
                            .labelsHidden().accessibilityIdentifier("fingerprinting")
                    }
                    Text("Makes this Mac harder to recognize across sites.")
                        .font(Theme.note.weight(.medium))
                }
            #endif
            if #available(macOS 26.4, *) {
                HStack {
                    Text("Hardened browsing")
                    Spacer()
                    Toggle("Hardened browsing", isOn: choice(\.hardened))
                        .labelsHidden().accessibilityIdentifier("hardened")
                }
                Text("Extra isolation disables fast JavaScript and may slow this site.")
                    .font(Theme.note.weight(.medium))
            }
            if page.activeProtection != policy.rules(site) {
                Text("Reload to apply changes. These choices last for this session.").font(Theme.note.bold())
            }
        }
        .toggleStyle(.switch)
        .controlSize(Theme.panelControl)
    }

    private func choice(_ key: WritableKeyPath<DocumentProtection, Bool>) -> Binding<Bool> {
        Binding {
            policy.rules(site)[keyPath: key]
        } set: { value in
            guard page.scriptSite == site, page.showingScripts, page.privacyStore?.protection === policy else { return }
            var rules = policy.rules(site)
            rules[keyPath: key] = value
            policy.set(site, to: rules)
        }
    }
}
