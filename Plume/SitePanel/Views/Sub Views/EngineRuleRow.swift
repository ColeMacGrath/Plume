import SwiftUI

/// One site rule: the site, its engine and a way to remove it.
struct EngineRuleRow: View {
    /// The rule shown.
    let rule: EngineRule
    /// The space's rules, changed in place.
    let choice: EngineChoice

    var body: some View {
        HStack {
            Text(verbatim: rule.site)
                .font(Theme.host)
                .lineLimit(1)
                .truncationMode(.head)
                .textSelection(.enabled)
                .help(Text(verbatim: rule.site))
            Spacer()
            ChoiceMenu(selected: EngineKind.allCases.firstIndex(of: rule.engine)) {
                ForEach(EngineKind.allCases, id: \.self) { kind in
                    Button {
                        choice.set(kind, for: rule.site)
                    } label: {
                        Text(kind.title)
                    }
                }
            } label: {
                Text(rule.engine.title)
            }
            .fixedSize()
            .accessibilityLabel("Engine for \(rule.site)")
            .accessibilityValue(Text(rule.engine.title))
            .accessibilityIdentifier("engineRuleChoice")
            Button("Remove") { choice.set(nil, for: rule.site) }
                .accessibilityIdentifier("removeEngineRule")
                .accessibilityHint(Text(verbatim: rule.site))
        }
    }
}
