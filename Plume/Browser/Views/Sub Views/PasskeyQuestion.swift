import SwiftUI

/// Asks before a website creates or uses a passkey.
struct PasskeyQuestion: View {
    /// The verified site and what it asks.
    let item: PageQuestion
    /// The request, already checked against the site.
    let prompt: PasskeyPrompt
    /// The receiver of the answer.
    let panels: PagePanels
    @Environment(\.plumeTheme) private var theme
    @FocusState private var refusing: Bool

    private var title: LocalizedStringResource {
        switch prompt {
        case .create: "Create a passkey?"
        case .choose: "Sign in with a passkey"
        case .exists: "You already have a passkey"
        case .missing: "No passkey for this site"
        }
    }

    private var explanation: LocalizedStringKey {
        switch prompt {
        case .create:
            "Sign in later with Touch ID or your Mac’s password. The passkey stays on this Mac, so keep another way to sign in."
        case .choose: "Touch ID or your Mac’s password confirms your choice."
        case .exists: "Plume keeps one for this account on this Mac. You can sign in with it."
        case .missing: "Plume has none on this Mac. Choose another way to sign in on the page."
        }
    }

    var body: some View {
        QuestionCard(width: Theme.message) {
            VStack(alignment: .leading, spacing: Theme.inset) {
                QuestionHeading(title: title, symbol: "person.badge.key.fill", site: item.site, compact: true)
                if case .create(let name) = prompt, !name.isEmpty {
                    Text(verbatim: name).font(Theme.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                }
                Text(explanation)
                    .font(Theme.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if case .choose(let passkeys) = prompt {
                    VStack(spacing: 0) {
                        ForEach(passkeys) { passkey in
                            LoginRow(
                                title: passkey.name.isEmpty ? Text("Passkey") : Text(verbatim: passkey.name),
                                detail: Text(verbatim: passkey.site), symbol: "person.badge.key.fill",
                                selected: false
                            ) { panels.finish(item, value: passkey.id.base64URL) }
                            .agrees()
                        }
                    }
                }
                HStack(spacing: Theme.space) {
                    switch prompt {
                    case .create:
                        cancel
                        // Return never agrees to a passkey. It could have been meant for the page.
                        Button("Create Passkey") { panels.finish(item, value: "") }.agrees()
                    case .choose(let passkeys):
                        cancel
                        if passkeys.count == 1, let only = passkeys.first {
                            Button("Sign in") { panels.finish(item, value: only.id.base64URL) }.agrees()
                        }
                    case .exists, .missing:
                        Button("OK") { panels.finish(item, value: "") }
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .buttonStyle(.glass)
            }
            .defaultFocus($refusing, true)
        }
        .privacySensitive()
    }

    private var cancel: some View {
        Button("Cancel") { panels.finish(item, value: nil) }
            .keyboardShortcut(.cancelAction)
            .focused($refusing)
    }
}

#if DEBUG
    #Preview("Create") {
        PasskeyQuestion(
            item: PageQuestion(site: "birds.example", kind: .alert, message: ""), prompt: .create(name: "robin"),
            panels: PagePanels())
    }
    #Preview("Choose") {
        PasskeyQuestion(
            item: PageQuestion(site: "birds.example", kind: .alert, message: ""),
            prompt: .choose(
                ["robin", String(repeating: "wren ", count: 30)].map {
                    SavedPasskey(
                        id: Data($0.utf8), site: "birds.example", user: Data([1]), name: $0, algorithm: .classic)
                }), panels: PagePanels())
    }
    #Preview("Missing") {
        PasskeyQuestion(
            item: PageQuestion(site: "birds.example", kind: .alert, message: ""), prompt: .missing,
            panels: PagePanels())
    }
#endif
