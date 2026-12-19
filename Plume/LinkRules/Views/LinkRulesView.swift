import SwiftUI

/// Edits explicit destinations for external links, separate from page navigation.
struct LinkRulesView: View {
    /// A local profile label supplied by the app.
    struct Space: Identifiable {
        /// The stable profile identity.
        let id: UUID
        /// The current user-facing name.
        let name: String
    }

    /// The installation's shared list.
    let model: LinkRulesModel
    /// Available ordinary profiles.
    let spaces: [Space]
    @Environment(\.plumeTheme) private var theme
    @State private var domain = ""
    @State private var target: LinkRule.Target?
    @State private var apps: [LinkBrowser]?
    @State private var finding = false
    @State private var proposed: [LinkRule]?

    private func name(_ target: LinkRule.Target) -> String {
        switch target {
        case .space(let id):
            spaces.first(where: { $0.id == id })?.name ?? String(localized: "Unavailable space")
        case .browser(let app): app.name
        }
    }

    @ViewBuilder private var destinations: some View {
        ForEach(spaces) { space in
            Button {
                target = .space(space.id)
            } label: {
                Text(verbatim: space.name)
            }
        }
        Divider()
        if let apps, !apps.isEmpty {
            ForEach(apps, id: \.self) { app in
                Button {
                    target = .browser(app)
                } label: {
                    Text(verbatim: app.name + " · " + app.team)
                }
            }
        } else {
            Button("Find browsers…", systemImage: "magnifyingglass") { finding = true }
                .disabled(finding)
        }
    }

    var body: some View {
        let host = LinkRule.domain(domain.trimmingCharacters(in: .whitespacesAndNewlines))
        let selected = target ?? spaces.first.map { LinkRule.Target.space($0.id) }
        let duplicate = model.rows.contains { $0.id == host }
        VStack(alignment: .leading, spacing: Theme.space) {
            Label("Link rules", systemImage: "arrow.triangle.branch").font(Theme.heading)
            Text("Open links from other apps in a chosen space or browser. Only the exact domain matches.")
                .foregroundStyle(theme.muted)
            HStack {
                TextField("meet.example", text: $domain).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Domain").accessibilityIdentifier("ruleDomain")
                Text("opens in")
                ChoiceMenu {
                    destinations
                } label: {
                    Text(verbatim: selected.map(name) ?? "…").lineLimit(1)
                }
                .frame(width: Theme.commandHost)
                .accessibilityIdentifier("ruleTarget")
                Button("Add rule") {
                    if let host, let selected { proposed = model.rows + [LinkRule(id: host, target: selected)] }
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.defaultAction)
                .disabled(host == nil || duplicate || selected == nil || model.rows.count >= 128 || !model.ready)
            }
            if finding {
                ProgressView("Finding signed browsers…").controlSize(.small)
            } else if let apps, apps.isEmpty {
                Text("No other eligible browsers found.").accessibilityIdentifier("noBrowsers")
            } else if apps != nil, case .space = selected {
                Text("Choose a browser from the destination menu.").foregroundStyle(theme.muted)
            }
            if model.failed {
                Text("Couldn’t save or read link rules. Reopen to try again.")
            } else if duplicate {
                Text("Remove the existing rule first.")
            } else if !domain.isEmpty && host == nil {
                Text("Enter just the domain, without a path or port.")
            } else if case .browser(let app) = selected {
                Text("The full link goes to the selected app.").font(.callout)
                Text(verbatim: app.identifier + " · " + app.team).font(.caption).monospaced()
            } else {
                Text("Links without a rule open in a new tab in the current space.").font(.callout).foregroundStyle(
                    theme.muted)
            }
            Divider()
            ScrollView {
                VStack(spacing: Theme.gap) {
                    if model.rows.isEmpty { Text("No link rules yet.").foregroundStyle(theme.muted).padding() }
                    ForEach(model.rows) { row in
                        HStack(spacing: Theme.inset) {
                            Image(systemName: "link").foregroundStyle(theme.accent).accessibilityHidden(true)
                            Text(verbatim: QuestionHeading.wrapped(row.id))
                                .monospaced().fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(Text(verbatim: row.id))
                            Text("opens in").foregroundStyle(theme.muted)
                            Text(verbatim: name(row.target)).font(Theme.body.bold()).fixedSize(
                                horizontal: false, vertical: true)
                            Spacer()
                            Button("Remove rule", systemImage: "trash") {
                                proposed = model.rows.filter { $0.id != row.id }
                            }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                            .accessibilityIdentifier("removeRule")
                            .accessibilityHint(Text(verbatim: row.id))
                        }
                        .padding(Theme.space)
                        .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.inset))
                    }
                }
            }
        }
        .privacySensitive()
        .padding(Theme.margin)
        .frame(minWidth: Theme.settings, idealWidth: Theme.commandWidth, minHeight: Theme.commandHeight)
        .foregroundStyle(theme.ink)
        .background(theme.surface)
        .disabled(model.busy || proposed != nil)
        .task { await model.load() }
        .task(id: finding) {
            guard finding else { return }
            let found = await LinkApplications.choices()
            guard !Task.isCancelled else { return }
            apps = found
            finding = false
        }
        .task(id: proposed) {
            guard let proposed else { return }
            await model.replace(proposed)
            if !model.failed { domain = "" }
            self.proposed = nil
        }
    }
}

#if DEBUG
    private extension LinkRulesView {
        static func sample(long: Bool = false, missing: Bool = false) -> some View {
            let space = Space(id: UUID(), name: "Studio")
            let host = (long ? String(repeating: "journal.", count: 24) : "") + "birds.example"
            let rule = LinkRule(id: host, target: .space(missing ? UUID() : space.id))
            return Self(model: LinkRulesModel(sample: [rule]), spaces: [space])
        }
    }

    #Preview("One rule") { LinkRulesView.sample() }
    #Preview("Long domain") { LinkRulesView.sample(long: true) }
    #Preview("Missing space") { LinkRulesView.sample(missing: true) }
    #Preview("Empty") { LinkRulesView(model: LinkRulesModel(storage: nil), spaces: []) }
#endif
