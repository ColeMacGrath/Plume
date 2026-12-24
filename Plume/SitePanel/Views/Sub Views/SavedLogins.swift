import SwiftUI

/// Lists the logins saved in a space, and controls whether Plume offers to save more.
struct SavedLogins: View {
    /// The space's logins.
    let vault: LoginVault
    @Environment(\.plumeTheme) private var theme
    @Environment(\.appearsActive) private var active
    @State private var filter = ""
    @State private var shown: (id: UUID, password: String)?
    @State private var erasing = false
    @State private var removing: SavedPasskey?

    private var foundPasskeys: [SavedPasskey] {
        filter.isEmpty
            ? vault.passkeys
            : vault.passkeys.filter {
                $0.site.localizedStandardContains(filter) || $0.name.localizedStandardContains(filter)
            }
    }

    private var found: [SavedLogin] {
        filter.isEmpty
            ? vault.logins
            : vault.logins.filter {
                $0.site.localizedStandardContains(filter) || $0.name.localizedStandardContains(filter)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Saved logins", systemImage: "key").font(Theme.questionTitle)
            Text(
                "Each password and passkey is sealed to this Mac’s Secure Enclave. Backups and iCloud sync leave them out."
            )
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            if vault.failed && !vault.ready {
                Text("Plume can’t read the saved logins on this Mac. They stay untouched until you remove them.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Remove All Logins…", role: .destructive) { erasing = true }
            } else {
                Toggle(
                    "Offer to save logins",
                    isOn: Binding(get: { vault.offers }, set: { value in Task { await vault.offer(value) } })
                )
                .accessibilityIdentifier("offerLogins")
                if vault.failed { Text("Couldn’t save that change. Try again.") }
                if vault.logins.isEmpty && vault.passkeys.isEmpty {
                    Text("No saved logins in this space.").foregroundStyle(theme.muted)
                } else {
                    TextField("Search logins", text: $filter)
                        .autocorrectionDisabled()
                        .controlSize(.large)
                    LazyVStack(alignment: .leading, spacing: Theme.gap) {
                        ForEach(foundPasskeys) { item in
                            Divider()
                            passkey(item)
                        }
                        ForEach(found) { item in
                            Divider()
                            row(item)
                        }
                    }
                }
                ForEach(vault.never.sorted(), id: \.self) { site in
                    Divider()
                    HStack {
                        Text(verbatim: site).font(Theme.host)
                        Text("Never saved").foregroundStyle(theme.muted)
                        Spacer()
                        Button("Allow") { Task { await vault.offer(true, on: site) } }
                            .accessibilityHint(Text(verbatim: site))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
        .task { await vault.prepare() }
        .onDisappear { shown = nil }
        .onChange(of: active) { if !active { shown = nil } }
        .task(id: shown?.id) {
            guard shown != nil else { return }
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            shown = nil
        }
        .confirmationDialog("Remove all logins saved in this space?", isPresented: $erasing) {
            Button("Remove All Logins", role: .destructive) { Task { await vault.erase() } }
        } message: {
            Text(
                "This deletes every password and passkey in this space and can’t be undone. Without another way to sign in, you can lose access to those accounts."
            )
        }
        .confirmationDialog("Remove this passkey?", isPresented: confirmingPasskey, presenting: removing) { item in
            Button("Remove Passkey", role: .destructive) { Task { await vault.remove(item) } }
        } message: { _ in
            Text("You can’t sign in with it again. Make sure you have another way into this account.")
        }
    }

    /// Losing the only passkey can lock a person out of an account.
    private var confirmingPasskey: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    private func passkey(_ item: SavedPasskey) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: item.site).font(Theme.host)
                if !item.name.isEmpty { Text(verbatim: item.name).foregroundStyle(theme.muted) }
                Text(item.algorithm == .quantum ? "Quantum-resistant passkey" : "Passkey")
                    .foregroundStyle(theme.muted)
            }
            Spacer()
            Button("Remove") { removing = item }
                .accessibilityHint(Text(verbatim: item.site))
        }
    }

    private func row(_ item: SavedLogin) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: item.site).font(Theme.host)
                if !item.name.isEmpty { Text(verbatim: item.name).foregroundStyle(theme.muted) }
                if let shown, shown.id == item.id {
                    Text(verbatim: shown.password).font(.body.monospaced()).textSelection(.enabled)
                }
            }
            Spacer()
            Button(shown?.id == item.id ? "Hide" : "Show") {
                if shown?.id == item.id { return shown = nil }
                Task { shown = await vault.password(for: item).map { (item.id, $0) } }
            }
            .accessibilityHint(Text(verbatim: item.site))
            Button("Remove") {
                shown = nil
                Task { await vault.remove(item) }
            }
            .accessibilityHint(Text(verbatim: item.site))
        }
    }
}

#if DEBUG
    #Preview("Empty") {
        SavedLogins(
            vault: LoginVault(file: LoginFile(space: UUID(), directory: nil, cipher: nil, keys: FakeLoginKeys())))
    }
#endif
