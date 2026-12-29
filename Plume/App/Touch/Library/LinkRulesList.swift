import SwiftUI

/// Chooses the space that opens links from other apps, for each site.
struct LinkRulesList: View {
    /// The registry that owns the rules and the spaces.
    let sessions: WindowSessions
    @State private var domain = ""
    @State private var space: UUID?

    private var host: String? { LinkRule.domain(domain.trimmingCharacters(in: .whitespacesAndNewlines)) }

    var body: some View {
        let model = sessions.linkRules, spaces = sessions.directory.listings
        let isTaken = model.rows.contains { $0.id == host }
        Form {
            Section {
                TextField("meet.example", text: $domain)
                    .accessibilityLabel("Domain")
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("Opens in", selection: $space) {
                    ForEach(spaces) { space in Text(verbatim: space.name).tag(UUID?.some(space.id)) }
                }
                Button("Add rule") { Task { await add() } }
                    .disabled(host == nil || isTaken || space == nil || model.rows.count >= 128 || !model.ready)
            } footer: {
                Group {
                    if model.failed {
                        Text("Couldn’t save or read link rules. Reopen to try again.")
                    } else if isTaken {
                        Text("Remove the existing rule first.")
                    } else if !domain.isEmpty, host == nil {
                        Text("Enter just the domain, without a path or port.")
                    } else {
                        Text("Open links from other apps in a chosen space. Only the exact domain matches.")
                    }
                }
                .muted()
            }
            if model.isUnreadable { UnreadableRules(model: model) }
            if !model.rows.isEmpty {
                Section {
                    ForEach(model.rows) { rule in
                        LabeledContent {
                            Text(verbatim: rule.target.name { id in spaces.first { $0.id == id }?.name }).muted()
                        } label: {
                            Text(verbatim: rule.id)
                        }
                        .swipeActions { Button("Remove rule", systemImage: "trash") { remove(rule) }.tint(.red) }
                        .contextMenu {
                            Button("Remove rule", systemImage: "trash", role: .destructive) { remove(rule) }
                        }
                    }
                }
            }
        }
        .disabled(model.busy)
        .navigationTitle("Link rules")
        .toolbarTitleDisplayMode(.inline)
        .task { await model.load() }
        .onAppear { space = space ?? spaces.first?.id }
    }

    private func add() async {
        guard let host, let space else { return }
        await sessions.linkRules.replace(sessions.linkRules.rows + [LinkRule(id: host, target: .space(space))])
        if !sessions.linkRules.failed { domain = "" }
    }

    private func remove(_ rule: LinkRule) {
        Task { await sessions.linkRules.replace(sessions.linkRules.rows.filter { $0.id != rule.id }) }
    }
}

#if DEBUG
    #Preview {
        NavigationStack { LinkRulesList(sessions: WindowSessions()) }
    }
#endif
