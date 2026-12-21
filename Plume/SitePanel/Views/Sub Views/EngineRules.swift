import SwiftUI

/// Lists the sites that open in a chosen engine, and adds, changes or removes them.
///
/// A rule covers the site and its subdomains. Rules apply to newly opened pages and typed addresses.
struct EngineRules: View {
    /// The space's default engine and rules.
    let choice: EngineChoice
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var input = ""
    /// The engine for the next rule.
    ///
    /// Nil offers the engine that isn't the default.
    @State private var engine: EngineKind?
    @State private var invalid = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Site rules", systemImage: "arrow.triangle.branch").font(Theme.questionTitle)
            Text("Open these sites and their subdomains with a chosen engine. Other sites use the default above.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Site, like example.com", text: $input)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .accessibilityIdentifier("engineRuleInput")
                    .onChange(of: input) { invalid = false }
                    .onSubmit(add)
                ChoiceMenu(selected: EngineKind.allCases.firstIndex(of: next)) {
                    ForEach(EngineKind.allCases, id: \.self) { kind in
                        Button {
                            engine = kind
                        } label: {
                            Text(kind.title)
                        }
                    }
                } label: {
                    Text(next.title)
                }
                .fixedSize()
                .accessibilityLabel("Engine for the new rule")
                .accessibilityValue(Text(next.title))
                .accessibilityIdentifier("engineRuleEngine")
                Button("Add Rule", action: add)
                    .disabled(input.isEmpty || !choice.hasRoom)
                    .accessibilityIdentifier("addEngineRule")
            }
            .controlSize(.large)
            if invalid {
                Text("Enter a site such as example.com, or paste its address. Leave out passwords.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !choice.hasRoom {
                Text("This space has the most site rules it can keep. Remove one to add another.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if choice.rules.isEmpty {
                Text("No site rules. Every site opens with \(choice.standard.title).")
                    .foregroundStyle(theme.muted)
                    .accessibilityIdentifier("engineRulesEmpty")
            }
            ForEach(choice.rules) { rule in
                VStack(alignment: .leading, spacing: Theme.gap) {
                    Divider()
                    EngineRuleRow(rule: rule, choice: choice)
                }
                .transition(.opacity)
            }
            if choice.unlisted > 0 {
                Divider()
                Text(
                    "\(choice.unlisted) earlier rules aren’t listed yet. Each appears here the next time you open its site."
                )
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                Button("Remove Earlier Rules", role: .destructive) { choice.forgetUnlisted() }
                    .accessibilityIdentifier("forgetEngineRules")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .snappy, value: choice.rules)
    }

    /// The engine the next rule gets.
    private var next: EngineKind { engine ?? choice.standard.other }

    private func add() {
        guard !input.isEmpty, choice.hasRoom else { return }
        guard let site = EngineChoice.site(from: input),
            choice.set(next, for: site)
        else {
            invalid = true
            return
        }
        input = ""
        editing = false
    }
}
