import SwiftUI

/// Chooses the engine that opens a space's pages unless a site has its own choice.
struct EngineSettings: View {
    /// The space's engine rules.
    let choice: EngineChoice
    /// Invoked only for a deliberate choice, never when the window appears.
    let select: (EngineKind) -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            Label("Browser engine", systemImage: "square.2.layers.3d").font(Theme.questionTitle)
            Picker("Open pages with", selection: Binding(get: { choice.standard }, set: { select($0) })) {
                ForEach(EngineKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!choice.available)
            .accessibilityIdentifier("defaultEngine")
            if choice.available {
                Text(
                    "Changing engines can reload the current tab. Save your work first. Sign-ins stay with each engine. Use Page → Engine for This Site to set an exception."
                )
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Chromium isn’t included in this copy of Plume.").foregroundStyle(theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
