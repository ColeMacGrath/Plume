import SwiftUI

/// Offers to save the login the person just used, without covering the page.
struct SaveLogin: View {
    /// The login waiting for a decision.
    let item: LoginDraft
    /// The page's login state.
    let login: PageLogin

    var body: some View {
        QuestionCard {
            VStack(alignment: .leading, spacing: Theme.inset) {
                QuestionHeading(
                    title: item.known ? "Update this password?" : "Save this login?", symbol: "key.fill",
                    site: item.site, compact: true)
                if !item.name.isEmpty {
                    Text(verbatim: item.name)
                        .font(Theme.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(
                    login.failed
                        ? "Plume couldn’t save this login. Nothing was stored."
                        : login.unsaved
                            ? "Plume couldn’t remember that choice. Allow a site you no longer need in Settings → Privacy, then try again."
                            : "It stays on this Mac. Filling it asks for Touch ID or your Mac’s password."
                )
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.space) {
                    if !item.known { Button("Never for This Site") { login.never(item) }.agrees() }
                    Spacer(minLength: 0)
                    Button("Not Now") { login.forget() }
                    Button(login.failed ? "Try Again" : item.known ? "Update" : "Save") { login.save(item) }
                        .buttonStyle(.glassProminent)
                        .agrees()
                        .accessibilityIdentifier("saveLogin")
                }
                .buttonStyle(.glass)
            }
        }
        .privacySensitive()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Save login")
    }
}

#if DEBUG
    #Preview("Save") {
        SaveLogin(
            item: LoginDraft(site: "birds.example", name: "robin", password: "", known: false),
            login: PageLogin())
    }
    #Preview("Update") {
        SaveLogin(
            item: LoginDraft(
                site: "birds.example", name: String(repeating: "robin", count: 20), password: "", known: true),
            login: PageLogin())
    }
#endif
